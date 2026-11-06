import Foundation
import HSControlCore

extension AppModel {

    // MARK: - MIDI

    func startMIDI() {
        midiInput.setHandlers(
            events: { event in
                Task { @MainActor [weak self] in
                    self?.processMIDIEvent(event)
                }
            },
            devices: { devices in
                Task { @MainActor [weak self] in
                    self?.midiDevices = devices
                    if self?.selectedMIDIDeviceID == nil { self?.selectedMIDIDeviceID = devices.first?.id }
                }
            }
        )
        do {
            try midiInput.start()
            midiDevices = midiInput.devices()
        } catch {
            statusMessage = "\(Loc.t("midi.startFailed")): \(error)"
        }
    }

    private func processMIDIEvent(_ event: MIDIEvent) {
        // Hotplug: MIDIInput đã phát Note Off trước khi ngắt, nên ở đây luôn nhất quán.
        guard isRecording, recSource == .midi else {
            if midiBounce, case .noteOn(let note, let velocity) = event.kind {
                bounceMIDI(note: note, velocity: velocity, channel: event.channel)
            }
            return
        }

        switch event.kind {
        case .noteOn(let note, let velocity):
            beginMIDINote(note: note, velocity: velocity, channel: event.channel, timestamp: event.timestampNanos)
        case .noteOff(let note, _):
            endMIDINote(note: note, channel: event.channel, timestamp: event.timestampNanos)
        case .controlChange(let controller, let value):
            recordMIDIControl(controller: controller, value: value, channel: event.channel, timestamp: event.timestampNanos)
        }
    }

    /// Bắn OSC ngay khi bấm pad, không cần REC.
    /// Phím đã Learn -> gửi đúng address + args đã học; chưa Learn mới dùng template.
    private func bounceMIDI(note: Int, velocity: Int, channel: Int) {
        if let learned = learnedMapping(note: note, channel: channel) {
            dispatchOSC(OSCMessage(address: learned.address, args: learned.args))
            return
        }
        let address = recorder.addressForMIDI(note: note, channel: channel, velocity: velocity)
        dispatchOSC(OSCMessage(address: address, args: [.int(Int32(velocity))]))
    }

    // MARK: - Ghi MIDI

    /// Note đang giữ, chờ Note Off để phân loại Trigger/Piano.
    struct PendingNote {
        var note: Int
        var channel: Int
        var velocity: Int
        var startNanos: UInt64
        var startFrame: Int
    }

    func beginMIDINote(note: Int, velocity: Int, channel: Int, timestamp: UInt64) {
        let frame = Int(transport.frame.rounded())
        pendingNotes["n\(note)c\(channel)"] = PendingNote(
            note: note,
            channel: channel,
            velocity: velocity,
            startNanos: timestamp,
            startFrame: frame
        )
    }

    func endMIDINote(note: Int, channel: Int, timestamp: UInt64) {
        let key = "n\(note)c\(channel)"
        guard let pending = pendingNotes.removeValue(forKey: key) else { return }

        let elapsedSeconds = MIDIClassifier.elapsedSeconds(
            startNanos: pending.startNanos,
            endNanos: timestamp
        )
        let durationFrames = max(0, Int(transport.frame.rounded()) - pending.startFrame)
        let classification = MIDIClassifier.classify(
            elapsedSeconds: elapsedSeconds,
            durationFrames: durationFrames,
            override: midiNoteMode
        )
        let mode = classification.mode

        guard var folder = activeFolder else { return }
        // Cue đã Learn -> dùng address + args thật; chưa Learn -> template + velocity.
        let mapping = learnedMapping(note: pending.note, channel: pending.channel)
        let address = mapping?.address
            ?? recorder.addressForMIDI(note: pending.note, channel: pending.channel, velocity: pending.velocity)
        let cueArgs = mapping?.args ?? [.int(Int32(pending.velocity))]

        let definition = CueDefinition(
            name: "\(note) \(channel)",
            address: address,
            args: cueArgs,
            mode: mode
        )
        folder.cues.append(definition)
        folder.placements.append(CuePlacement(
            cueID: definition.id,
            frame: pending.startFrame,
            durationFrames: classification.durationFrames,
            laneName: recLaneName
        ))
        commitFolder(folder, label: Loc.t("undo.recordMIDI"))
    }

    /// Mapping đã Learn cho một phím: address + args gốc của message được học.
    /// Args gốc quan trọng: /connect thường mang [1], copy nguyên để Resolume hiểu đúng.
    struct LearnedMIDIMapping {
        var address: String
        var args: [OSCArg]
    }

    /// Nếu user đã learn một OSC address cho phím này, dùng đúng address + args đó.
    /// Không ép Piano vào template mặc định khi đã có cue learned.
    private func learnedMapping(note: Int, channel: Int) -> LearnedMIDIMapping? {
        let key = "n\(note)c\(channel)"
        if let learned = midiAddressMap[key] { return learned }
        if osLearnEnabled, let observed = learn.lastObservation() {
            let mapping = LearnedMIDIMapping(address: observed.address, args: observed.args)
            midiAddressMap[key] = mapping
            return mapping
        }
        return nil
    }

    /// CC -> Float. V1 chỉ ghi/hiển thị/lưu, KHÔNG playback automation.
    ///
    /// Gộp thành MỘT cue cho mỗi (controller, channel) trong phiên REC:
    /// nếu tạo cue mới cho từng CC event thì một cú kéo fader sẽ sinh hàng trăm cue
    /// và làm hỏng timeline. Giá trị cuối + khoảng thời gian được lưu lại.
    ///
    /// TODO(v2): Float automation playback + keyframe curve.
    private func recordMIDIControl(controller: Int, value: Int, channel: Int, timestamp: UInt64) {
        guard var folder = activeFolder else { return }
        let key = "cc\(controller)c\(channel)"
        let frame = Int(transport.frame.rounded())
        let address = recorder.addressForMIDI(note: controller, channel: channel)

        if let existingIndex = folder.placements.firstIndex(where: {
            floatControllers[$0.id] == key
        }) {
            folder.placements[existingIndex].durationFrames = max(
                0,
                frame - folder.placements[existingIndex].frame
            )
            if let cueID = folder.cues.firstIndex(where: { $0.id == folder.placements[existingIndex].cueID }) {
                folder.cues[cueID].args = [.float(Float(value) / 127)]
            }
            commitFolderNoUndo(folder)
            return
        }

        let definition = CueDefinition(
            name: "CC\(controller)",
            address: address,
            args: [.float(Float(value) / 127)],
            mode: .float,
            note: "cc"
        )
        folder.cues.append(definition)
        let placement = CuePlacement(
            cueID: definition.id,
            frame: frame,
            laneName: recLaneName
        )
        folder.placements.append(placement)
        floatControllers[placement.id] = key
        commitFolder(folder, label: Loc.t("undo.recordMIDI"))
    }

    // MARK: - REC lifecycle

    func toggleRecording() {
        if isRecording {
            endRecordingIfNeeded()
        } else {
            beginRecording()
        }
    }

    func beginRecording() {
        guard var folder = activeFolder else { return }
        isRecording = true
        if let recLaneIndex = folder.lanes.firstIndex(where: { $0.kind == .record }) {
            folder.recLaneID = folder.lanes[recLaneIndex].id
            recLaneName = folder.lanes[recLaneIndex].name
        }
        // Overwrite: xoá MỘT LẦN phạm vi từ playhead tới cuối.
        let startFrame = Int(transport.frame.rounded())
        recorder.filterPreset = recFilter
        recorder.filterRegex = recFilterRegex
        recorder.midiTemplate = midiTemplate
        recorder.noteMode = midiNoteMode
        let range: Range<Int>? = recMode == .overwrite ? startFrame..<Int.max : nil
        recorder.begin(
            folder: &folder,
            atFrame: startFrame,
            laneName: recLaneName,
            mode: recMode,
            overwriteRange: range
        )
        project.updateFolder(folder)
        engine.updateActiveFolder(folder)
        if recSource == .osc { ensureReceiverForRecording() }
        syncOSCDecodeGate()
        hub.setEchoSuppression(enabled: true)
        statusMessage = Loc.t("status.recOn")
    }

    func endRecordingIfNeeded() {
        guard isRecording else { return }
        isRecording = false
        midiInput.releaseAllNotes()
        pendingNotes.removeAll()
        floatControllers.removeAll()
        guard let folder = activeFolder else { return }
        if let snapshot = recorder.end() {
            // Một phiên REC = MỘT undo step.
            var restored = folder
            restored.placements = snapshot.placements
            restored.cues = snapshot.cues
            undoHistory(for: folder.id).record(restored, label: Loc.t("undo.recordSession"))
            ensureRecLane(folderID: folder.id)
        }
        project.updateFolder(folder)
        engine.updateActiveFolder(folder)
        syncOSCDecodeGate()
        if !oscReceiverActive { oscReceiver.stop() }
        hub.setEchoSuppression(enabled: false)
        statusMessage = Loc.t("status.recOff")
        markDirty()
    }

    func prepareRecordingOnPlay() {
        guard isRecording else { return }
        // Overwrite cần xoá phạm vi tại đúng thời điểm bắt đầu phát.
        guard var folder = activeFolder else { return }
        let startFrame = Int(transport.frame.rounded())
        recorder.cancel(folder: &folder)
        let range: Range<Int>? = recMode == .overwrite ? startFrame..<Int.max : nil
        recorder.begin(
            folder: &folder,
            atFrame: startFrame,
            laneName: recLaneName,
            mode: recMode,
            overwriteRange: range
        )
        project.updateFolder(folder)
        engine.updateActiveFolder(folder)
    }

    /// Ghi một OSC message vào Bài đang mở.
    ///
    /// Chống tự ghi lại lệnh của chính mình: khi REC bật, cue cũ vẫn bắn ra Resolume,
    /// Resolume phản hồi /connect, và nếu không lọc thì app sẽ ghi chính message vừa gửi.
    /// So khớp address + args trong cửa sổ ±2 frame.
    func recordOSCMessage(_ message: OSCMessage) {
        guard var folder = activeFolder else { return }
        let frame = Int(transport.frame.rounded())
        if hub.isSelfEcho(message, frame: frame) { return }
        guard recorder.ingest(
            folder: &folder,
            message: message,
            frame: frame,
            laneName: recLaneName
        ) != nil else { return }
        project.updateFolder(folder)
        engine.updateActiveFolder(folder)
    }
}

extension AppModel {

    /// Cập nhật nội dung Bài trong phiên REC mà KHÔNG tạo thêm undo step.
    /// Cả phiên REC là một undo duy nhất (xem endRecordingIfNeeded).
    func commitFolderNoUndo(_ folder: Folder) {
        guard folder.id == activeFolderID else { return }
        project.updateFolder(folder)
        engine.updateActiveFolder(folder)
        contentRevision &+= 1
        markDirty()
    }
}

import Foundation
import CoreGraphics
import HSControlCore

/// Trạng thái xem/chỉnh timeline. Không ảnh hưởng timecode.
extension AppModel {

    // Zoom: 0.5 -> 800 px/s theo spec, slider logarit.
    static let minPixelsPerSecond: Double = 0.5
    static let maxPixelsPerSecond: Double = 800
    static let defaultViewportSeconds: Double = 180
    /// Bề rộng pixel quy ước cho viewport mặc định (5 px/s x 180 s = 900 px).
    static let defaultViewportWidth: Double = 900

    /// Zoom mặc định = 180 s trên 900 px = 5 px/s.
    ///
    /// KHÔNG phải midpoint của slider logarit: 50% slider tương ứng ~20 px/s (~45 s).
    /// Vì vậy "Reset Zoom" phải set thẳng px/s, không kéo slider về 0.5.
    static var defaultPixelsPerSecond: Double {
        defaultViewportWidth / defaultViewportSeconds
    }

    /// Độ dài viewport theo bề rộng quy ước ở trên (giây).
    var viewportSeconds: Double {
        guard timelinePixelsPerSecond > 0 else { return Self.defaultViewportSeconds }
        return Self.defaultViewportWidth / timelinePixelsPerSecond
    }

    /// 0...1 <-> px/s theo thang log.
    var zoomSlider: Double {
        get {
            let value = timelinePixelsPerSecond
            let low = log(Self.minPixelsPerSecond)
            let high = log(Self.maxPixelsPerSecond)
            guard high > low else { return 0.5 }
            return min(max((log(max(value, low)) - low) / (high - low), 0), 1)
        }
        set {
            let low = log(Self.minPixelsPerSecond)
            let high = log(Self.maxPixelsPerSecond)
            let clamped = min(max(newValue, 0), 1)
            timelinePixelsPerSecond = exp(low + (high - low) * clamped)
        }
    }

    func setZoomSlider(_ value: Double) {
        zoomSlider = value
    }

    /// Đưa timeline về khung nhìn mặc định: 5 px/s (~180 s), bắt đầu từ 0 s.
    ///
    /// Chỉ đụng state XEM (zoom/scroll). KHÔNG đụng project duration, vị trí cue/audio
    /// hay playhead — nên reset khi đang phát không làm nhảy timecode.
    func resetZoom() {
        viewPixelsPerSecond = Self.defaultPixelsPerSecond
        viewStartSeconds = 0
    }

    /// Pixels per second hiện tại (mặc định tính theo viewport 180s).
    var timelinePixelsPerSecond: Double {
        get {
            if let stored = viewPixelsPerSecond { return stored }
            return Self.defaultPixelsPerSecond
        }
        set {
            viewPixelsPerSecond = min(max(newValue, Self.minPixelsPerSecond), Self.maxPixelsPerSecond)
        }
    }

    var viewStartSeconds: Double {
        get { viewStartSecondsStored }
        set { viewStartSecondsStored = max(0, newValue) }
    }

    var converterVisible: Bool {
        get { converterVisibleStored }
        set { converterVisibleStored = newValue }
    }

    /// Chuyển đổi fps khi nội dung đã có cue: giữ nguyên giây, đổi frame.
    func setPlaybackEndMode(_ mode: PlaybackEndMode) {
        engine.setPlaybackEndMode(mode)
        project.settings.playbackEndMode = mode
        markDirty()
    }

    func setSMPTEInput(_ enabled: Bool) {
        // V1: SMPTE chỉ là flag lưu và hiển thị, KHÔNG decode LTC.
        project.settings.smpteInput = enabled
        markDirty()
    }

    // MARK: - Lựa chọn cue/clip

    func selectCue(_ id: UUID, additive: Bool) {
        if additive {
            if selectedCueIDs.contains(id) {
                selectedCueIDs.remove(id)
            } else {
                selectedCueIDs.insert(id)
            }
        } else {
            selectedCueIDs = [id]
        }
        selectedClipID = nil
    }

    func clearSelection() {
        selectedCueIDs.removeAll()
        selectedClipID = nil
    }

    func selectClip(_ id: UUID) {
        selectedClipID = id
        selectedCueIDs.removeAll()
    }

    var selectedCuePlacements: [CuePlacement] {
        guard let folder = activeFolder else { return [] }
        return folder.placements.filter { selectedCueIDs.contains($0.id) }
    }

    var selectedClip: AudioClip? {
        guard let folder = activeFolder, let id = selectedClipID else { return nil }
        return folder.audioClips.first { $0.id == id }
    }

    var selectedCueDefinition: CueDefinition? {
        guard let folder = activeFolder, let first = selectedCueIDs.first else { return nil }
        guard let placement = folder.placements.first(where: { $0.id == first }) else { return nil }
        return folder.cue(withID: placement.cueID)
    }

    // MARK: - Biên tập cue

    func deleteSelection() {
        guard var folder = activeFolder else { return }
        let cueIDs = selectedCueIDs
        guard !cueIDs.isEmpty else {
            if let clipID = selectedClipID { deleteClip(clipID) }
            return
        }
        // Cue trên lane khoá không được xoá; các cue khác vẫn xoá bình thường.
        let deletable = Set(folder.placements.filter { placement in
            cueIDs.contains(placement.id) && !folder.isLaneLocked(named: placement.laneName)
        }.map(\.id))
        if deletable.count < cueIDs.count { statusMessage = Loc.t("lane.lockedHint") }
        guard !deletable.isEmpty else {
            selectedCueIDs.subtract(cueIDs.subtracting(deletable))
            return
        }
        let removedCueIDs = Set(folder.placements.filter { deletable.contains($0.id) }.map(\.cueID))
        folder.placements.removeAll { deletable.contains($0.id) }
        // Xoá definition mồ côi.
        let remaining = Set(folder.placements.map(\.cueID))
        folder.cues.removeAll { removedCueIDs.contains($0.id) && !remaining.contains($0.id) }
        selectedCueIDs.removeAll()
        commitFolder(folder, label: Loc.t("undo.deleteCue"))
    }

    func updateCuePlacement(_ placementID: UUID, frame: Int? = nil, duration: Int? = nil, enabled: Bool? = nil) {
        guard var folder = activeFolder,
              let index = folder.placements.firstIndex(where: { $0.id == placementID }) else { return }
        // Lane khoá: chặn SỬA (kéo/trim/đổi duration). Xem và phát vẫn bình thường.
        guard !folder.isLaneLocked(named: folder.placements[index].laneName) else {
            statusMessage = Loc.t("lane.lockedHint")
            return
        }
        if let frame { folder.placements[index].frame = max(0, frame) }
        if let duration { folder.placements[index].durationFrames = max(0, duration) }
        if let enabled { folder.placements[index].isEnabled = enabled }
        commitFolder(folder, label: Loc.t("undo.editCue"))
    }

    func updateCueDefinition(_ updated: CueDefinition) {
        guard var folder = activeFolder,
              let index = folder.cues.firstIndex(where: { $0.id == updated.id }) else { return }
        folder.cues[index] = updated
        commitFolder(folder, label: Loc.t("undo.editCue"))
    }

    func addCue(address: String, args: [OSCArg], atFrame frame: Int, laneName: String) {
        guard var folder = activeFolder else { return }
        let definition = CueDefinition(
            name: Recorder.cueName(from: address),
            address: address,
            args: args,
            mode: .trigger
        )
        folder.cues.append(definition)
        let placement = CuePlacement(
            cueID: definition.id,
            frame: max(0, frame),
            laneName: laneName
        )
        folder.placements.append(placement)
        commitFolder(folder, label: Loc.t("undo.addCue"))
        selectedCueIDs = [placement.id]
    }

    // MARK: - Biên tập audio

    func deleteClip(_ clipID: UUID) {
        guard var folder = activeFolder else { return }
        if let clip = folder.audioClips.first(where: { $0.id == clipID }),
           folder.isLaneLocked(id: clip.laneID) {
            statusMessage = Loc.t("lane.lockedHint")
            return
        }
        folder.audioClips.removeAll { $0.id == clipID }
        if selectedClipID == clipID { selectedClipID = nil }
        commitFolder(folder, label: Loc.t("undo.deleteClip"))
    }

    func updateAudioClip(_ clip: AudioClip) {
        guard var folder = activeFolder,
              let index = folder.audioClips.firstIndex(where: { $0.id == clip.id }) else { return }
        // Lane khoá: chặn move/trim/đổi thuộc tính clip.
        guard !folder.isLaneLocked(id: folder.audioClips[index].laneID) else {
            statusMessage = Loc.t("lane.lockedHint")
            return
        }
        folder.audioClips[index] = clip
        commitFolder(folder, label: Loc.t("undo.editClip"))
    }

    /// Move clip: đổi timelineStart, giữ source.
    func moveClip(_ clipID: UUID, toTimelineSeconds seconds: Double) {
        guard var clip = activeFolder?.audioClips.first(where: { $0.id == clipID }) else { return }
        clip.move(toTimelineStart: seconds)
        updateAudioClip(clip)
    }

    /// Trim mép trái/phải. Trả clip đã sửa để view có thể kéo tiếp.
    func trimClip(_ clipID: UUID, newSourceStart: Double? = nil, newSourceEnd: Double? = nil) {
        guard var clip = activeFolder?.audioClips.first(where: { $0.id == clipID }) else { return }
        if let newSourceStart { clip.trimStart(toSource: newSourceStart) }
        if let newSourceEnd { clip.trimEnd(toSource: newSourceEnd) }
        updateAudioClip(clip)
    }

    /// Cut tại frame: tách clip đang chọn thành 2 segment cùng source.
    @discardableResult
    func cutClip(_ clipID: UUID, atFrame frame: Int) -> Bool {
        guard var folder = activeFolder,
              let index = folder.audioClips.firstIndex(where: { $0.id == clipID }) else { return false }
        guard !folder.isLaneLocked(id: folder.audioClips[index].laneID) else {
            statusMessage = Loc.t("lane.lockedHint")
            return false
        }
        let seconds = Double(frame) / transport.fps.value
        guard let (left, right) = folder.audioClips[index].split(atTimelineSeconds: seconds) else { return false }
        folder.audioClips[index] = left
        folder.audioClips.insert(right, at: index + 1)
        commitFolder(folder, label: Loc.t("undo.cutClip"))
        return true
    }

    /// Cut cue tại frame: rút ngắn cue đang chọn tới frame.
    @discardableResult
    func cutCue(_ placementID: UUID, atFrame frame: Int) -> Bool {
        guard var folder = activeFolder,
              let index = folder.placements.firstIndex(where: { $0.id == placementID }) else { return false }
        let placement = folder.placements[index]
        guard !folder.isLaneLocked(named: placement.laneName) else {
            statusMessage = Loc.t("lane.lockedHint")
            return false
        }
        let newDuration = max(0, frame - placement.frame)
        guard newDuration > 0 else { return false }
        folder.placements[index].durationFrames = newDuration
        commitFolder(folder, label: Loc.t("undo.cutCue"))
        return true
    }

    func duplicateClip(_ clipID: UUID) {
        guard var folder = activeFolder,
              let clip = folder.audioClips.first(where: { $0.id == clipID }) else { return }
        guard !folder.isLaneLocked(id: clip.laneID) else {
            statusMessage = Loc.t("lane.lockedHint")
            return
        }
        let copy = clip.duplicated(atTimelineStart: clip.timelineEnd)
        folder.audioClips.append(copy)
        commitFolder(folder, label: Loc.t("undo.duplicateClip"))
        selectedClipID = copy.id
    }
}

extension AppModel {

    // MARK: - Waveform cache cho view

    func peaksSnapshot() -> [UUID: [PeakLevel]] {
        peakLevels
    }

    func storePeaks(_ levels: [PeakLevel], for songID: UUID) {
        peakLevels[songID] = levels
        // Bump để timeline biết cần vẽ lại waveform vừa decode xong.
        peakRevision &+= 1
    }
}

extension AppModel {

    /// Tạo cue từ một dòng monitor (nút +).
    func addCue(fromMonitor row: OSCMonitor.Row) {
        guard var folder = activeFolder else { return }
        let frame = Int(transport.frame.rounded())
        let definition = CueDefinition(
            name: Recorder.cueName(from: row.address),
            address: row.address,
            args: row.args,
            mode: .trigger
        )
        folder.cues.append(definition)
        folder.placements.append(CuePlacement(
            cueID: definition.id,
            frame: frame,
            durationFrames: defaultCueDurationFrames,
            laneName: recLaneName
        ))
        commitFolder(folder, label: Loc.t("undo.addCue"))
    }
}

extension AppModel {

    /// Dời mọi cue đang chọn theo delta frame. Dùng cho kéo nhóm trên timeline.
    ///
    /// Delta được tính từ vị trí chuột nên phải áp trên snapshot đầu thao tác; nếu áp cộng dồn
    /// mỗi tick, cue sẽ chạy nhanh gấp nhiều lần. Vì vậy model lưu mốc gốc khi bắt đầu kéo.
    func moveSelectedCues(by delta: Int) {
        guard var folder = activeFolder, !selectedCueIDs.isEmpty else { return }
        let base = interactionBaseFrames
        if base.isEmpty {
            for placement in folder.placements where selectedCueIDs.contains(placement.id) {
                interactionBaseFrames[placement.id] = placement.frame
            }
        }
        for index in folder.placements.indices {
            let id = folder.placements[index].id
            guard let origin = interactionBaseFrames[id] else { continue }
            // Lane khoá: giữ nguyên mốc gốc, không dời theo nhóm.
            guard !folder.isLaneLocked(named: folder.placements[index].laneName) else { continue }
            folder.placements[index].frame = max(0, origin + delta)
        }
        commitFolderNoUndo(folder)
    }

    func resetInteractionBaseFrames() {
        interactionBaseFrames.removeAll(keepingCapacity: true)
    }
}

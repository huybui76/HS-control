import Foundation

/// Vòng lặp engine 10 ms và các quy tắc thời gian của nó.
extension PlaybackEngine {

    // MARK: - Engine loop

    func startEngineLoop() {
        stopEngineLoop()
        let source = DispatchSource.makeTimerSource(queue: engineQueue)
        source.schedule(
            deadline: .now(),
            repeating: Self.engineIntervalSeconds,
            leeway: .milliseconds(1)
        )
        source.setEventHandler { [weak self] in self?.engineTick() }
        timer = source
        source.resume()
    }

    func stopEngineLoop() {
        timer?.cancel()
        timer = nil
    }

    /// Một tick engine (10 ms). KHÔNG cộng frame; mọi thời gian đọc từ clock hoặc sample.
    func engineTick() {
        let isPlaying = stateLock.withLock { $0.engineState == .playing }
        guard isPlaying else { return }
        // Snapshot đã cache: 5000 cue không phải sắp xếp lại mỗi 10 ms.
        guard let snapshot = currentFolderSnapshot() else { return }
        let settings = stateLock.withLock { $0.project.settings }

        let time = clock.currentFrame()

        // 1) Bắn cue đến hạn.
        fireDueCues(cues: snapshot.cues, frame: time, revision: snapshot.revision)

        // 2) Duy trì voice audio.
        syncAudioVoices(snapshot: snapshot, settings: settings, frame: time)

        // 3) Lấy clock từ audio nếu có master hợp lệ.
        let updatedFrame = syncClockFromAudio(snapshot: snapshot, fallbackFrame: time)

        // 4) Xử lý cuối timeline.
        handlePlaybackBoundary(snapshot: snapshot, settings: settings, frame: updatedFrame)
    }

    func fireDueCues(cues: [FlatCue], frame: Double, revision: UInt64? = nil) {
        // Cue bị xoá trong lúc Piano đang mở: phải nhả note, nếu không Resolume treo clip.
        let orphans = scheduler.takeOpenPiano(notIn: Set(cues.map(\.placement.id)))
        for cue in orphans { sendCue(cue, isRelease: true, frame: frame) }

        let due = scheduler.dueCues(cues, at: frame, revision: revision)
        for cue in due {
            // TODO(v2): Float automation playback — V1 KHÔNG phát lại Float.
            // Float chỉ được ghi/hiển thị/lưu; nếu fire ở đây sẽ gửi OSC sai giờ.
            guard cue.definition.mode != .float else { continue }
            if cue.definition.mode == .piano {
                scheduler.openPiano(cue)
            }
            sendCue(cue, isRelease: false, frame: frame)
        }
        let releases = scheduler.dueReleases(at: frame)
        for cue in releases {
            sendCue(cue, isRelease: true, frame: frame)
        }
    }

    /// `frame` được truyền xuống để tầng app chặn echo từ Resolume khi đang REC.
    /// Nhả mọi Piano đang mở. Gọi ở MỌI đường ngắt transport (pause/stop/seek/đổi Bài/loop).
    ///
    /// Thiếu bước này thì note/clip bên Resolume bị treo vĩnh viễn khi dừng giữa lúc
    /// đang giữ phím — lỗi show-stopping vì lần diễn sau clip vẫn còn bật.
    func releaseOpenPianoNotes(frame: Double) {
        let pending = scheduler.takeOpenPiano()
        guard !pending.isEmpty else { return }
        for cue in pending { sendCue(cue, isRelease: true, frame: frame) }
    }

    func sendCue(_ cue: FlatCue, isRelease: Bool, frame: Double) {
        guard !cue.definition.address.isEmpty else { return }
        let args = isRelease ? releaseArgs(for: cue.definition) : cue.definition.args
        let message = OSCMessage(address: cue.definition.address, args: args)
        oscDispatch?(message)
        outgoingHook?(message, frame)
        monitor?.recordOutgoing(message, targetName: "cue", timestampNanos: DispatchTime.now().uptimeNanoseconds)
    }

    /// Piano-off: dùng releaseArgs nếu có; nếu không, giữ address và gửi 0/false cho arg đầu.
    func releaseArgs(for definition: CueDefinition) -> [OSCArg] {
        if let release = definition.releaseArgs { return release }
        switch definition.args.first {
        case .some(.int): return [.int(0)]
        case .some(.float): return [.float(0)]
        case .some(.bool): return [.bool(false)]
        default: return definition.args
        }
    }

    /// Bật/tắt voice theo vị trí playhead. Mỗi clip là một voice độc lập.
    ///
    /// Chỉ start voice chưa chạy và stop voice đã rời khỏi vùng active — không restart
    /// mỗi tick (restart sẽ reset sample clock và làm timecode giật).
    func syncAudioVoices(snapshot: FolderSnapshot, settings: Settings, frame: Double) {
        let seconds = frame / settings.fps.value
        let active = AudioClockPolicy.activeClips(in: snapshot.audioClips, atTimelineSeconds: seconds)
        let activeIDs = Set(active.map(\.id))

        let runningIDs = stateLock.withLock { $0.activeVoiceIDs }
        for clipID in runningIDs where !activeIDs.contains(clipID) {
            audio.stop(clipID: clipID)
        }

        guard let lookup = songURLLookup else { return }
        for clip in active where !runningIDs.contains(clip.id) {
            guard let url = lookup(clip.songID) else { continue }
            do {
                try audio.start(
                    clip: clip,
                    songURL: url,
                    songID: clip.songID,
                    timelineSeconds: seconds,
                    rate: clock.speed
                )
            } catch {
                // Một clip hỏng không được làm sập engine.
                continue
            }
        }
        stateLock.withLock { $0.activeVoiceIDs = activeIDs }

        audio.updateGains(clips: snapshot.audioClipsByID)
    }

    /// Đồng bộ TimecodeClock theo audio master.
    ///
    /// Đây là chỗ DUY NHẤT được anchor clock từ audio. Việc chọn nguồn do AudioClockPolicy quyết định:
    /// Music ưu tiên, SFX chỉ fallback khi không còn Music — nên SFX mới bắt đầu không cướp clock.
    func syncClockFromAudio(snapshot: FolderSnapshot, fallbackFrame: Double) -> Double {
        let fps = snapshot.fps
        // Chỉ voice đã có sample position mới được làm nguồn clock. Nếu node vừa start
        // và chưa render frame nào, `lastRenderTime` là nil — dùng nó sẽ kéo timecode về sourceStart.
        let voices = audio.snapshot().filter { $0.isPlaying && $0.hasSamplePosition }
        let candidates = voices.map { voice in
            AudioClockPolicy.Candidate(
                clipID: voice.clipID,
                type: voice.type,
                timelineStart: snapshot.audioClipsByID[voice.clipID]?.timelineStart ?? 0,
                sourceStart: 0,
                isActive: true
            )
        }
        guard let selection = AudioClockPolicy.selectMaster(from: candidates),
              let voice = voices.first(where: { $0.clipID == selection.clipID }) else {
            recordClockSource("monotonic", masterClipID: nil)
            return fallbackFrame
        }

        let audioFrame = max(0, voice.timelinePosition * fps.value)
        // Ngưỡng hiệu chỉnh tập trung ở ClockCorrection để test được mà không cần hardware.
        let correction = ClockCorrection.apply(
            fallbackFrame: fallbackFrame,
            audioFrame: audioFrame,
            softFactor: Self.softCorrectionFactor,
            hardFrames: Self.hardResyncFrames
        )
        let clockFrame = correction.frame
        switch correction.kind {
        case .hard:
            // Lệch lớn: anchor tuyệt đối. Không reset về 0, không nhảy về sourceStart.
            clock.anchor(to: clockFrame)
        case .soft:
            // Lệch nhỏ: hiệu chỉnh mềm để không thấy giật từng buffer.
            clock.anchor(to: clockFrame)
        case .none:
            break
        }

        recordClockSource(selection.type == .music ? "music" : "sfx", masterClipID: selection.clipID)
        return clockFrame
    }

    func recordClockSource(_ source: String, masterClipID: UUID?) {
        stateLock.withLock { state in
            state.clockSource = source
            if let clipID = masterClipID { state.lastMasterClipID = clipID }
        }
    }

    /// Loop và contentEndPlus10. 180s chỉ là khung nhìn mặc định, không phải giới hạn project.
    func handlePlaybackBoundary(snapshot: FolderSnapshot, settings: Settings, frame: Double) {
        let contentEnd = snapshot.contentEndSeconds
        let totalSeconds = contentEnd > 0 ? contentEnd : 180
        let totalFrames = max(1, totalSeconds * settings.fps.value)

        if settings.loop, frame >= totalFrames {
            releaseOpenPianoNotes(frame: frame)
            clock.seek(to: 0)
            scheduler.seek(to: 0, cues: snapshot.cues, revision: snapshot.revision)
            audio.stopAll()
            stateLock.withLock {
                $0.lastMasterClipID = nil
                $0.activeVoiceIDs.removeAll()
            }
            return
        }

        guard settings.playbackEndMode == .contentEndPlus10 else { return }
        let stopFrame = playbackEndFrame(snapshot: snapshot, fps: settings.fps)
        guard stopFrame.isFinite, frame >= stopFrame else { return }

        clock.seek(to: stopFrame)
        pauseLocked(seekToStart: false)
    }

    func playbackEndFrame(snapshot: FolderSnapshot, fps: FPS) -> Double {
        guard snapshot.contentEndSeconds > Self.minimumAutoStopContentSeconds else { return .infinity }
        return (snapshot.contentEndSeconds + 10) * fps.value
    }

    func playbackEndFrame(folder: Folder, fps: FPS) -> Double {
        let end = folder.contentEndSeconds(fps: fps)
        guard end > Self.minimumAutoStopContentSeconds else { return .infinity }
        return (end + 10) * fps.value
    }
}

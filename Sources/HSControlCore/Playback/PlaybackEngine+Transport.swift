import Foundation

/// Transport: play / pause / stop / seek / speed / loop / fps / volume.
extension PlaybackEngine {

    public func play() {
        engineQueue.sync {
            let (folder, settings) = stateLock.withLock { ($0.project.activeFolder, $0.project.settings) }
            guard let folder else { return }

            clock.setSpeed(folder.playbackState?.speed ?? clock.speed)
            clock.setFPS(settings.fps)

            // Nếu đang ở cuối và chế độ contentEndPlus10 -> bắt đầu lại từ 0.
            let frame = clock.currentFrame()
            if settings.playbackEndMode == .contentEndPlus10 {
                let stopFrame = playbackEndFrame(folder: folder, fps: settings.fps)
                if stopFrame.isFinite, frame >= stopFrame {
                    clock.seek(to: 0)
                    scheduler.reset()
                }
            }

            let cues = folder.flattenedCues()
            scheduler.seek(to: clock.currentFrame(), cues: cues, revision: stateLock.withLock { $0.revision })

            // Không có audio engine vẫn phải chạy được bằng monotonic clock.
            try? audio.prepare()
            audio.setMasterVolume(settings.masterVolume)

            clock.play()
            stateLock.withLock { state in
                state.engineState = .playing
                state.clockSource = "monotonic"
                for index in state.project.songs.indices where state.project.songs[index].id == folder.id {
                    // Giữ nguyên các trường view (zoom/scroll) của Bài, chỉ cập nhật transport.
                    var playback = state.project.songs[index].playbackState ?? PlaybackState()
                    playback.playheadFrame = clock.currentFrame()
                    playback.isPlaying = true
                    playback.speed = clock.speed
                    state.project.songs[index].playbackState = playback
                }
            }
            startEngineLoop()
            notifyStateChange()
        }
    }

    public func pause() {
        engineQueue.sync { pauseLocked(seekToStart: false) }
    }

    public func stop() {
        engineQueue.sync { pauseLocked(seekToStart: true) }
    }

    public func togglePlayPause() {
        if clock.isPlaying { pause() } else { play() }
    }

    func pauseLocked(seekToStart: Bool) {
        let frame = clock.currentFrame()
        // Nhả Piano TRƯỚC khi dừng: nếu không, note/clip bên Resolume treo tới lần chạy sau.
        releaseOpenPianoNotes(frame: frame)
        clock.pause()
        audio.stopAll()
        scheduler.reset()
        if seekToStart { clock.seek(to: 0) }

        stateLock.withLock { state in
            state.engineState = seekToStart ? .stopped : .paused
            state.lastMasterClipID = nil
            state.activeVoiceIDs.removeAll()
            if let id = state.project.activeSongID,
               let index = state.project.songs.firstIndex(where: { $0.id == id }) {
                // GIỮ speed của Bài — nếu tạo PlaybackState() mới, speed bị reset về 1×
                // và lần Play kế tiếp sẽ chạy sai tốc độ.
                var playback = state.project.songs[index].playbackState ?? PlaybackState()
                playback.isPlaying = false
                playback.playheadFrame = seekToStart ? 0 : frame
                playback.speed = clock.speed
                state.project.songs[index].playbackState = playback
            }
        }
        stopEngineLoop()
        notifyStateChange()
    }

    public func seek(to frame: Double) {
        engineQueue.sync {
            // NaN/infinity không được đi tiếp: mọi phép Int() phía sau sẽ trap.
            let target = frame.isFinite ? max(0, frame) : 0
            // Seek khi Piano đang mở: nhả note của vị trí cũ trước khi nhảy.
            releaseOpenPianoNotes(frame: clock.currentFrame())
            clock.seek(to: target)
            let (cues, revision) = stateLock.withLock {
                ($0.project.activeFolder?.flattenedCues() ?? [], $0.revision)
            }
            scheduler.seek(to: target, cues: cues, revision: revision)
            audio.stopAll()
            stateLock.withLock {
                $0.lastMasterClipID = nil
                $0.activeVoiceIDs.removeAll()
            }
            if clock.isPlaying { startEngineLoop() }
            notifyStateChange()
        }
    }

    public func nudge(frames: Double) {
        guard frames.isFinite else { return }
        seek(to: clock.currentFrame() + frames)
    }

    public func setSpeed(_ speed: Double) {
        guard speed.isFinite else { return }
        engineQueue.sync {
            clock.setSpeed(speed)
            // Rate đổi -> voice phải khởi động lại với rate mới, tại đúng frame hiện tại.
            audio.stopAll()
            let currentFrame = clock.currentFrame()
            releaseOpenPianoNotes(frame: currentFrame)
            let (cues, revision) = stateLock.withLock {
                ($0.project.activeFolder?.flattenedCues() ?? [], $0.revision)
            }
            scheduler.seek(to: currentFrame, cues: cues, revision: revision)
            stateLock.withLock { state in
                state.lastMasterClipID = nil
                state.activeVoiceIDs.removeAll()
                if let id = state.project.activeSongID,
                   let index = state.project.songs.firstIndex(where: { $0.id == id }) {
                    var playback = state.project.songs[index].playbackState ?? PlaybackState()
                    playback.speed = speed
                    state.project.songs[index].playbackState = playback
                }
            }
            notifyStateChange()
        }
    }

    public func setLoop(_ value: Bool) {
        stateLock.withLock { $0.project.settings.loop = value }
        notifyStateChange()
    }

    public func setFPS(_ fps: FPS) {
        engineQueue.sync {
            clock.setFPS(fps)
            stateLock.withLock { $0.project.settings.fps = fps }
            notifyStateChange()
        }
    }

    public func setPlaybackEndMode(_ mode: PlaybackEndMode) {
        stateLock.withLock { $0.project.settings.playbackEndMode = mode }
        notifyStateChange()
    }

    public func setMasterVolume(_ volume: Double) {
        let clamped = min(max(volume, 0), 1)
        audio.setMasterVolume(clamped)
        stateLock.withLock { $0.project.settings.masterVolume = clamped }
    }

    /// Chuyển Bài. Mỗi Bài giữ playhead/state riêng — không rò state.
    public func selectFolder(id: UUID) {
        engineQueue.sync {
            // Đổi Bài khi Piano đang mở: nhả note của Bài cũ trước khi rời.
            releaseOpenPianoNotes(frame: clock.currentFrame())
            audio.stopAll()
            scheduler.reset()
            stopEngineLoop()
            stateLock.withLock { state in
                state.project.activeSongID = id
                state.engineState = .stopped
                state.clockSource = "monotonic"
                state.lastMasterClipID = nil
                state.activeVoiceIDs.removeAll()
            }
            let savedFrame = stateLock.withLock { state -> Double in
                guard let folder = state.project.activeFolder,
                      let playback = folder.playbackState, !playback.isPlaying else { return 0 }
                return playback.playheadFrame
            }
            clock.stop(at: savedFrame)
            notifyStateChange()
        }
    }
}

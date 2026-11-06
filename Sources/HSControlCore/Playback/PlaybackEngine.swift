import Foundation
import os

/// Trạng thái transport mà UI được phép đọc. Chỉ snapshot, không phải nguồn thời gian.
public struct TransportSnapshot: Sendable, Equatable {
    public var frame: Double
    public var fps: FPS
    public var timecode: String
    public var isPlaying: Bool
    public var speed: Double
    public var loop: Bool
    public var activeSongID: UUID?
    public var activeSongName: String
    public var nextCueTimecode: String?
    public var nextCueName: String?
    public var remainingSeconds: Double?
    public var clockSource: String
    public var contentEndSeconds: Double
    public var timelineDurationSeconds: Double

    public static let empty = TransportSnapshot(
        frame: 0,
        fps: .default,
        timecode: "00:00:00:00",
        isPlaying: false,
        speed: 1,
        loop: false,
        activeSongID: nil,
        activeSongName: "",
        nextCueTimecode: nil,
        nextCueName: nil,
        remainingSeconds: nil,
        clockSource: "monotonic",
        contentEndSeconds: 0,
        timelineDurationSeconds: 180
    )

    /// Vị trí hiện tại tính bằng giây — dẫn xuất từ frame, không phải nguồn thời gian riêng.
    public var seconds: Double { FrameMath.framesToSeconds(frame, fps: fps) }

    public var contentEndFraction: Double {
        guard timelineDurationSeconds > 0 else { return 0 }
        return min(max(seconds / timelineDurationSeconds, 0), 1)
    }
}

/// Ghép TimecodeClock + AudioPlaybackEngine + CueScheduler + OSC sender.
///
/// Đây là nơi DUY NHẤT quyết định currentFrame trong lúc chạy:
/// - audio master đang active -> suy frame từ sample time của voice đó,
/// - không có audio -> monotonic clock,
/// - chuyển nguồn -> anchor, không nhảy frame.
///
/// Phần vòng lặp engine và transport được tách file để mỗi file < 500 dòng.
public final class PlaybackEngine {

    // State bảo vệ bằng stateLock; engine tick chạy tuần tự trên engineQueue.

    /// Khoảng resync cứng: lệch quá ngưỡng này thì anchor lại vào audio.
    public static let hardResyncFrames = 1.5
    /// Hệ số hiệu chỉnh mềm mỗi tick để không thấy giật.
    public static let softCorrectionFactor = 0.02
    public static let engineIntervalSeconds = 0.010
    /// Nội dung ngắn hơn mốc này thì không bao giờ tự dừng.
    public static let minimumAutoStopContentSeconds = 180.0

    public enum EngineState: Sendable, Equatable {
        case stopped
        case playing
        case paused
    }

    struct State {
        var project: Project
        var engineState: EngineState = .stopped
        var clockSource: String = "monotonic"
        var lastMasterClipID: UUID?
        /// Tăng mỗi khi nội dung Bài thay đổi — dùng để invalidate FolderSnapshot.
        var revision: UInt64 = 0
        var cached: FolderSnapshot?
        /// Tập clip đang có voice, để chỉ start/stop khi thay đổi.
        var activeVoiceIDs: Set<UUID> = []
    }

    let stateLock = OSAllocatedUnfairLock(initialState: State(project: .empty()))
    let engineQueue = DispatchQueue(label: "com.hs.control.playback.engine", qos: .userInteractive)
    let clock: TimecodeClock
    let audio: AudioPlaybackEngine
    let sender: OSCSender
    let monitor: OSCMonitor?
    var scheduler = CueScheduler()
    var timer: DispatchSourceTimer?

    /// Trả URL file cho một songID. Do tầng app cung cấp (bookmark resolution).
    var songURLLookup: (@Sendable (UUID) -> URL?)?
    /// Bắn OSC. Do tầng app cung cấp để tách receiver/sender.
    var oscDispatch: (@Sendable (OSCMessage) -> Void)?
    /// Gọi kèm frame khi vừa bắn cue — tầng app dùng để chống tự ghi echo.
    var outgoingHook: (@Sendable (OSCMessage, Double) -> Void)?
    /// Báo UI khi trạng thái đổi (play/pause/stop), không gọi mỗi tick.
    /// Bảo vệ riêng để `notifyStateChange` không phải re-enter `engineQueue` (sẽ deadlock
    /// vì nó được gọi từ chính engineQueue).
    let handlerLock = OSAllocatedUnfairLock<(@Sendable (TransportSnapshot) -> Void)?>(initialState: nil)

    public init(
        clock: TimecodeClock = TimecodeClock(),
        audio: AudioPlaybackEngine = AudioPlaybackEngine(),
        sender: OSCSender = OSCSender(),
        monitor: OSCMonitor? = nil
    ) {
        self.clock = clock
        self.audio = audio
        self.sender = sender
        self.monitor = monitor
    }

    deinit {
        timer?.cancel()
        audio.shutdown()
        sender.shutdown()
    }

    // MARK: - Cấu hình

    public func configure(
        songURL: @escaping @Sendable (UUID) -> URL?,
        oscDispatch: @escaping @Sendable (OSCMessage) -> Void,
        outgoing: (@Sendable (OSCMessage, Double) -> Void)? = nil,
        onStateChange: (@Sendable (TransportSnapshot) -> Void)? = nil
    ) {
        handlerLock.withLock { $0 = onStateChange }
        engineQueue.sync {
            self.songURLLookup = songURL
            self.oscDispatch = oscDispatch
            self.outgoingHook = outgoing
        }
    }

    // MARK: - Truy cập project

    public func project() -> Project {
        stateLock.withLock { $0.project }
    }

    public func setProject(_ project: Project, resetTransport: Bool = true) {
        stateLock.withLock { state in
            state.project = project
            state.revision &+= 1
            state.cached = nil
            state.activeVoiceIDs.removeAll()
        }
        clock.setFPS(project.settings.fps)
        audio.setMasterVolume(project.settings.masterVolume)
        if resetTransport {
            audio.stopAll()
            scheduler.reset()
            clock.stop(at: 0)
            stateLock.withLock {
                $0.engineState = .stopped
                $0.clockSource = "monotonic"
                $0.lastMasterClipID = nil
            }
        }
        notifyStateChange()
    }

    public func updateActiveFolder(_ folder: Folder) {
        stateLock.withLock { state in
            state.project.updateFolder(folder)
            state.revision &+= 1
        }
        notifyStateChange()
    }

    public var activeFolder: Folder? {
        stateLock.withLock { $0.project.activeFolder }
    }

    /// Snapshot cho UI 60 Hz.
    ///
    /// KHÔNG dựng lại danh sách cue mỗi lần gọi: `folder.flattenedCues()` sắp xếp toàn bộ
    /// placement và `contentEndSeconds` lại gọi nó lần nữa — với 5000 cue việc đó tốn ~16 ms
    /// mỗi frame, đủ để main thread tụt xuống dưới 30 fps khi đang diễn.
    /// Dùng `FolderSnapshot` đã cache theo revision.
    public func snapshot() -> TransportSnapshot {
        let frame = clock.currentFrame()
        return buildSnapshot(frame: frame)
    }

    public func timecodeSnapshot() -> TimecodeSnapshot {
        clock.snapshot()
    }

    // MARK: - Snapshot cho UI

    func buildSnapshot(frame: Double) -> TransportSnapshot {
        let (project, engineState, clockSource) = stateLock.withLock {
            ($0.project, $0.engineState, $0.clockSource)
        }
        let settings = project.settings
        let folder = project.activeFolder
        let fps = settings.fps

        // Cache theo revision: chỉ sắp xếp lại khi nội dung Bài thực sự đổi.
        let cached = currentFolderSnapshot()
        let cues = cached?.cues ?? []
        let next: FlatCue?
        if cues.isEmpty {
            next = nil
        } else {
            let index = CueScheduler.upperBound(cues, frame: frame)
            next = index < cues.count ? cues[index] : nil
        }
        let contentEnd = cached?.contentEndSeconds ?? 0
        let timelineDuration = max(180, contentEnd)

        var remaining: Double?
        if contentEnd > 0 {
            remaining = max(0, contentEnd - frame / fps.value)
        }

        return TransportSnapshot(
            frame: frame,
            fps: fps,
            timecode: FrameMath.timecodeString(frame: frame, fps: fps),
            isPlaying: engineState == .playing,
            speed: clock.speed,
            loop: settings.loop,
            activeSongID: folder?.id,
            activeSongName: folder?.name ?? "",
            nextCueTimecode: next.map { FrameMath.timecodeString(frame: Double($0.placement.frame), fps: fps) },
            nextCueName: next?.definition.name,
            remainingSeconds: remaining,
            clockSource: clockSource,
            contentEndSeconds: contentEnd,
            timelineDurationSeconds: timelineDuration
        )
    }

    func notifyStateChange() {
        let current = snapshot()
        let handler = handlerLock.withLock { $0 }
        handler?(current)
    }
}

// @unchecked Sendable: toàn bộ mutable state nằm sau `stateLock` hoặc chỉ chạy trên `engineQueue`,
// và các tham chiếu con (clock/audio/sender) đều đã là Sendable.
extension PlaybackEngine: @unchecked Sendable {}

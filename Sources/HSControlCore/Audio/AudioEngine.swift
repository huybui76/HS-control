import Foundation
import AVFoundation
import HSControlObjCShim

/// Một voice đang phát một AudioClip. Mỗi clip có player node RIÊNG.
///
/// Vì sao không dùng chung một node: mỗi clip có thể có sample rate/định dạng khác nhau,
/// và ta cần biết chính xác sample position của clip đang là master clock.
public struct AudioVoiceSnapshot: Sendable, Equatable {
    public var clipID: UUID
    public var type: AudioClipType
    public var isPlaying: Bool
    /// Vị trí trong FILE NGUỒN (giây).
    public var sourcePosition: Double
    /// Vị trí timeline suy ra từ source position.
    public var timelinePosition: Double
    public var gain: Double
    public var sampleRate: Double
    /// false khi player node chưa render frame nào — lúc đó KHÔNG được anchor clock vào audio.
    public var hasSamplePosition: Bool
}

/// Engine audio dùng AVAudioEngine + AVAudioPlayerNode.
///
/// Nguyên tắc:
/// - Không dùng AVAudioPlayer.currentTime.
/// - Vị trí lấy từ `player.lastRenderTime -> playerTime(forNodeTime:) -> sampleTime -> seconds`.
/// - Mỗi AudioClip instance là một voice độc lập; không có "main audio" riêng.
/// - Mute/fade chỉ đổi gain, không đổi clock.
/// - Tốc độ phát != 1 dùng AVAudioUnitTimePitch riêng cho từng voice; mapping source <-> timeline
///   không đổi (rate chỉ ảnh hưởng tốc độ thời gian thực).
public final class AudioPlaybackEngine: @unchecked Sendable {

    // @unchecked Sendable: mọi thao tác AVAudioEngine đi qua `queue` tuần tự,
    // còn snapshot cho UI đi qua `stateLock`. Không có đường nào chạm engine ngoài queue.

    public enum EngineError: Error, Sendable {
        case engineStartFailed(String)
        case fileOpenFailed(String)
        case noOutputDevice
    }

    private final class Voice {
        let clip: AudioClip
        let songID: UUID
        let player: AVAudioPlayerNode
        let timePitch: AVAudioUnitTimePitch?
        let sampleRate: Double
        /// Vị trí NGUỒN (giây) ứng với sampleTime = 0 của node.
        ///
        /// KHÔNG phải clip.sourceStart: `scheduleSegment(startingFrame:)` khiến sampleTime đếm
        /// từ frame đầu của segment, nên phải dùng đúng vị trí đã seek tới. Sai chỗ này
        /// làm timecode tụt về đầu clip sau mỗi lần seek.
        let sourceAnchorSeconds: Double
        let rate: Double
        var gain: Double
        var finished = false

        init(
            clip: AudioClip,
            songID: UUID,
            player: AVAudioPlayerNode,
            timePitch: AVAudioUnitTimePitch?,
            sampleRate: Double,
            rate: Double,
            sourceAnchorSeconds: Double
        ) {
            self.clip = clip
            self.songID = songID
            self.player = player
            self.timePitch = timePitch
            self.sampleRate = sampleRate
            self.sourceAnchorSeconds = sourceAnchorSeconds
            self.rate = rate
            self.gain = 0
        }

        /// Số frame nguồn đã render. Với time-pitch, `sampleTime` của player node đếm frame nguồn
        /// đã đưa vào unit, nên đây vẫn là vị trí trong FILE.
        func sourcePositionSeconds() -> Double? {
            guard let renderTime = player.lastRenderTime,
                  let playerTime = player.playerTime(forNodeTime: renderTime),
                  playerTime.isSampleTimeValid else { return nil }
            let renderedSeconds = Double(playerTime.sampleTime) / sampleRate
            return sourceAnchorSeconds + max(0, renderedSeconds)
        }
    }

    private let queue = DispatchQueue(label: "com.hs.control.audio.engine", qos: .userInteractive)
    /// Tham chiếu yếu tới chính engine, dùng trong callback của AVAudioEngine.
    private let selfBox = WeakBox()
    private let stateLock = NSLock()
    private let engine = AVAudioEngine()
    private var voices: [UUID: Voice] = [:]
    private var engineRunning = false
    private var currentRate: Double = 1

    public init() {
        selfBox.value = self
    }

    // MARK: - Vòng đời

    public func prepare() throws {
        try queue.sync { try ensureEngineRunningLocked() }
    }

    private func ensureEngineRunningLocked() throws {
        if engineRunning, engine.isRunning { return }
        // Chạm mainMixerNode để AVAudioEngine khởi tạo output node.
        // Nếu chưa có node nào, prepare/start sẽ ném "inputNode != nullptr || outputNode != nullptr".
        _ = engine.mainMixerNode
        var prepareError: NSError?
        // Bọc @try/@catch ở ObjC: AVAudioEngine ném NSException, Swift không catch được.
        guard HSAudioPrepareEngine(engine, &prepareError) else {
            throw EngineError.engineStartFailed(prepareError?.localizedDescription ?? "prepare failed")
        }
        var startError: NSError?
        guard HSAudioStartEngine(engine, &startError) else {
            engineRunning = false
            throw EngineError.engineStartFailed(startError?.localizedDescription ?? "start failed")
        }
        engineRunning = true
    }

    public func shutdown() {
        queue.sync {
            stopAllLocked()
            if engine.isRunning { engine.stop() }
            engineRunning = false
        }
    }

    public var isRunning: Bool {
        queue.sync { engine.isRunning }
    }

    /// Audio có sẵn trên máy này không. UI dùng để cảnh báo thay vì im lặng.
    public static func isHardwareAvailable() -> Bool {
        AudioHardware.hasUsableOutput()
    }

    public var rate: Double {
        queue.sync { currentRate }
    }

    // MARK: - Phát

    /// Bắt đầu một clip tại đúng vị trí timeline. Nếu voice đã tồn tại thì không restart
    /// (tránh click và tránh nhảy clock).
    public func start(
        clip: AudioClip,
        songURL: URL,
        songID: UUID,
        timelineSeconds: Double,
        rate: Double
    ) throws {
        try queue.sync {
            try ensureEngineRunningLocked()

            let localSource = clip.sourcePosition(atTimelineSeconds: timelineSeconds)
            let clampedSource = min(max(localSource, clip.sourceStart), clip.sourceEnd)
            let remaining = clip.sourceEnd - clampedSource
            guard remaining > 0.001 else { return }

            // Voice đã tồn tại cho clip này: KHÔNG restart. Restart mỗi tick sẽ reset sample clock
            // về 0 và kéo timecode lùi lại (đúng lỗi cần tránh).
            if let existing = voices[clip.id], abs(existing.rate - rate) < 0.0001, !existing.finished {
                return
            }

            let file: AVAudioFile
            do {
                file = try AVAudioFile(forReading: songURL)
            } catch {
                throw EngineError.fileOpenFailed("\(error)")
            }

            let format = file.processingFormat
            let startFrame = AVAudioFramePosition((clampedSource * format.sampleRate).rounded())
            let available = max(0, file.length - startFrame)
            let requested = AVAudioFramePosition((remaining * format.sampleRate).rounded())
            let frameCount = AVAudioFrameCount(min(requested, available))
            guard frameCount > 0 else { return }

            stopLocked(clipID: clip.id)

            let player = AVAudioPlayerNode()
            engine.attach(player)

            var pitch: AVAudioUnitTimePitch?
            if abs(rate - 1) > 0.0001 {
                let unit = AVAudioUnitTimePitch()
                unit.rate = Float(min(max(rate, 0.25), 4))
                engine.attach(unit)
                engine.connect(player, to: unit, format: format)
                engine.connect(unit, to: engine.mainMixerNode, format: format)
                pitch = unit
            } else {
                engine.connect(player, to: engine.mainMixerNode, format: format)
            }

            let voice = Voice(
                clip: clip,
                songID: songID,
                player: player,
                timePitch: pitch,
                sampleRate: format.sampleRate,
                rate: rate,
                sourceAnchorSeconds: clampedSource
            )
            currentRate = rate

            // AVAudioEngine giữ closure này tới khi buffer phát xong. Chụp `queue` và hộp
            // tham chiếu yếu thay vì `self`: closure @Sendable chụp biến `self` bị Swift 6
            // coi là truy cập chéo isolation, còn `selfBox` là hằng nên an toàn.
            let clipID = clip.id
            player.scheduleSegment(
                file,
                startingFrame: startFrame,
                frameCount: frameCount,
                at: nil,
                completionCallbackType: .dataPlayedBack
            ) { [queue, selfBox] _ in
                queue.async { selfBox.value?.markFinished(clipID: clipID) }
            }
            player.volume = 0
            player.play()

            voices[clip.id] = voice
        }
    }

    /// Dừng một voice. Không ảnh hưởng voice khác.
    public func stop(clipID: UUID) {
        queue.async { [weak self] in
            self?.stopLocked(clipID: clipID)
        }
    }

    public func stopAll() {
        queue.async { [weak self] in
            self?.stopAllLocked()
        }
    }

    private func stopLocked(clipID: UUID) {
        guard let voice = voices.removeValue(forKey: clipID) else { return }
        voice.player.stop()
        engine.detach(voice.player)
        if let pitch = voice.timePitch { engine.detach(pitch) }
    }

    private func stopAllLocked() {
        let all = voices
        voices.removeAll(keepingCapacity: true)
        for (_, voice) in all {
            voice.player.stop()
            engine.detach(voice.player)
            if let pitch = voice.timePitch { engine.detach(pitch) }
        }
    }

    /// Hộp tham chiếu yếu — tránh capture `self` trong closure @Sendable.
    final class WeakBox: @unchecked Sendable {
        weak var value: AudioPlaybackEngine?
    }

    private func markFinished(clipID: UUID) {
        guard let voice = voices[clipID] else { return }
        voice.finished = true
        voices.removeValue(forKey: clipID)
        voice.player.stop()
        engine.detach(voice.player)
        if let pitch = voice.timePitch { engine.detach(pitch) }
    }

    // MARK: - Gain

    /// Cập nhật gain cho toàn bộ voice theo fade/volume/mute của clip.
    /// Đây là amplitude-only: KHÔNG ảnh hưởng timecode.
    public func updateGains(clips: [UUID: AudioClip]) {
        queue.async { [weak self] in
            guard let self else { return }
            for (clipID, voice) in self.voices {
                guard let clip = clips[clipID] else { continue }
                let sourcePosition = voice.sourcePositionSeconds() ?? clip.sourceStart
                let target = clip.outputGain(masterVolume: 1, atSourceSeconds: sourcePosition)
                let current = Double(voice.player.volume)
                // Ramp nhỏ tại chỗ để tránh zipper noise, vẫn bám fade.
                let next = current + (target - current) * 0.35
                voice.gain = next
                voice.player.volume = Float(min(max(next, 0), 1))
            }
        }
    }

    /// Đặt volume tổng ngay lập tức.
    public func setMasterVolume(_ value: Double) {
        let clamped = Float(min(max(value, 0), 1))
        queue.async { [weak self] in
            self?.engine.mainMixerNode.outputVolume = clamped
        }
    }

    // MARK: - Đọc vị trí (clock source)

    /// Snapshot toàn bộ voice. UI và clock policy cùng đọc từ đây.
    ///
    /// PHẢI chạy trên `queue`: `lastRenderTime` của AVAudioPlayerNode ném NSException nếu node
    /// đã bị detach (voice vừa kết thúc / vừa stop). Đọc từ queue loại bỏ hoàn toàn race đó.
    public func snapshot() -> [AudioVoiceSnapshot] {
        queue.sync { snapshotLocked() }
    }

    private func snapshotLocked() -> [AudioVoiceSnapshot] {
        var result: [AudioVoiceSnapshot] = []
        result.reserveCapacity(voices.count)
        for (clipID, voice) in voices {
            let samplePosition = voice.sourcePositionSeconds()
            let source = samplePosition ?? voice.clip.sourceStart
            result.append(AudioVoiceSnapshot(
                clipID: clipID,
                type: voice.clip.type,
                isPlaying: voice.player.isPlaying && !voice.finished,
                sourcePosition: source,
                timelinePosition: voice.clip.timelinePosition(atSourceSeconds: source),
                gain: voice.gain,
                sampleRate: voice.sampleRate,
                hasSamplePosition: samplePosition != nil
            ))
        }
        return result
    }

    /// Vị trí nguồn của một clip theo sample clock của chính nó.
    /// Trả nil nếu voice không tồn tại hoặc chưa render.
    public func sourcePosition(clipID: UUID) -> Double? {
        queue.sync {
            guard let voice = voices[clipID] else { return nil }
            return voice.sourcePositionSeconds()
        }
    }

    public var activeClipIDs: [UUID] {
        queue.sync { Array(voices.keys) }
    }
}

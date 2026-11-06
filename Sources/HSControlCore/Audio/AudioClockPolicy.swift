import Foundation

/// Công thức chọn audio master clock. Đây là phần dễ sai nhất của toàn bộ app.
///
/// Quy tắc cứng:
/// 1. Music đang active tại playhead -> Music là master.
/// 2. Nhiều Music active -> chọn deterministic (timelineStart nhỏ nhất, rồi id) — KHÔNG ngẫu nhiên.
/// 3. Không có Music active -> fallback clip audio active, cùng tiêu chí deterministic.
/// 4. Không có clip nào -> monotonic clock.
///
/// TUYỆT ĐỐI không dùng "player node vừa render xong" làm tiêu chí.
public enum AudioClockPolicy {

    public struct Candidate: Equatable, Sendable {
        public var clipID: UUID
        public var type: AudioClipType
        public var timelineStart: Double
        public var sourceStart: Double
        public var isActive: Bool

        public init(clipID: UUID, type: AudioClipType, timelineStart: Double, sourceStart: Double, isActive: Bool) {
            self.clipID = clipID
            self.type = type
            self.timelineStart = timelineStart
            self.sourceStart = sourceStart
            self.isActive = isActive
        }
    }

    public struct Selection: Equatable, Sendable {
        public var clipID: UUID
        public var type: AudioClipType

        public init(clipID: UUID, type: AudioClipType) {
            self.clipID = clipID
            self.type = type
        }
    }

    /// Chọn clock source. `candidates` là toàn bộ clip đang thực sự phát (isActive = true).
    ///
    /// Thứ tự ưu tiên: Music trước. Trong cùng loại: timelineStart nhỏ hơn thắng; hoà thì UUID nhỏ hơn.
    /// Nhờ vậy SFX mới bắt đầu ở giữa timeline KHÔNG cướp clock của Music đang chạy.
    public static func selectMaster(from candidates: [Candidate]) -> Selection? {
        let active = candidates.filter(\.isActive)
        guard !active.isEmpty else { return nil }
        let music = active.filter { $0.type == .music }
        let pool = music.isEmpty ? active : music
        let ordered = pool.sorted { lhs, rhs in
            if lhs.timelineStart != rhs.timelineStart { return lhs.timelineStart < rhs.timelineStart }
            return lhs.clipID.uuidString < rhs.clipID.uuidString
        }
        guard let winner = ordered.first else { return nil }
        return Selection(clipID: winner.clipID, type: winner.type)
    }

    /// Xác định clip nào đang active tại thời điểm t.
    public static func activeClips(in clips: [AudioClip], atTimelineSeconds t: Double) -> [AudioClip] {
        clips.filter { $0.isActive(atTimelineSeconds: t) }
    }

    /// Clip dùng làm preview khi đang pause — chọn Music trước, sau đó clip bất kỳ.
    public static func previewClip(in clips: [AudioClip], atTimelineSeconds t: Double) -> AudioClip? {
        let active = activeClips(in: clips, atTimelineSeconds: t)
        if let music = active.first(where: { $0.type == .music }) { return music }
        return active.first
    }
}

/// Hiệu chỉnh clock khi audio làm master.
///
/// Tách thành hàm thuần để kiểm chứng được mà không cần audio hardware.
/// Ngưỡng `soft = 0.02`, `hard = 1.5` frame là hành vi đã ổn định từ M7 — KHÔNG tune lại.
public enum ClockCorrection {

    public enum Kind: Equatable, Sendable {
        /// Lệch dưới ngưỡng nhiễu: giữ nguyên frame suy từ monotonic.
        case none
        /// Lệch nhỏ: kéo dần về audio, tránh giật từng buffer.
        case soft
        /// Lệch lớn: anchor tuyệt đối theo audio.
        case hard
    }

    public struct Result: Equatable, Sendable {
        public var kind: Kind
        public var frame: Double
    }

    public static func apply(
        fallbackFrame: Double,
        audioFrame: Double,
        softFactor: Double = PlaybackEngine.softCorrectionFactor,
        hardFrames: Double = PlaybackEngine.hardResyncFrames
    ) -> Result {
        guard fallbackFrame.isFinite, audioFrame.isFinite else {
            return Result(kind: .none, frame: fallbackFrame.isFinite ? fallbackFrame : 0)
        }
        let delta = audioFrame - fallbackFrame
        if abs(delta) > hardFrames {
            return Result(kind: .hard, frame: audioFrame)
        }
        if abs(delta) > 0.01 {
            return Result(kind: .soft, frame: fallbackFrame + delta * softFactor)
        }
        return Result(kind: .none, frame: fallbackFrame)
    }
}

/// Quy tắc chuyển clock source KHÔNG được nhảy frame.
///
/// Khi đổi nguồn (Music -> SFX, Audio -> monotonic), phải mang theo absolute timeline frame
/// hiện tại sang anchor mới. Không reset = 0, không nhảy về sourceStart.
public enum ClockHandoff {

    /// Frame cần giữ lại khi chuyển sang nguồn mới.
    public static func handoffFrame(currentFrame: Double, newSourceFirstFrame: Double?) -> Double {
        let base = max(0, currentFrame)
        guard let newSourceFirstFrame, newSourceFirstFrame.isFinite else { return base }
        // Nếu nguồn mới bắt đầu trước frame hiện tại, vẫn giữ frame hiện tại (tuyệt đối).
        return max(base, newSourceFirstFrame)
    }

    /// Frame suy ra từ sample audio, dùng để anchor lại TimecodeClock.
    public static func frame(
        fromAudioPosition audioPosition: Double,
        clip: AudioClip,
        fps: FPS
    ) -> Double {
        let timelineSeconds = FrameMath.timelineSeconds(
            audioPosition: audioPosition,
            timelineStart: clip.timelineStart,
            sourceStart: clip.sourceStart
        )
        return max(0, timelineSeconds * fps.value)
    }
}

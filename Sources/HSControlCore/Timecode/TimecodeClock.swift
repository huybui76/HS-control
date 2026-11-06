import Foundation
import os

/// NGUỒN THỜI GIAN DUY NHẤT của toàn bộ ứng dụng.
///
/// Không có chỗ nào khác được phép làm `frame += 1`. Mọi tiến trình đều hỏi clock này.
/// Công thức: currentFrame = anchorFrame + elapsedMonotonic × fps × speed.
/// Seek/nudge/scrub chỉ đổi anchor, không cộng dồn tick.
public final class TimecodeClock: @unchecked Sendable {

    private struct State {
        var anchorFrame: Double
        var anchorNanos: UInt64
        var fps: FPS
        var speed: Double
        var isPlaying: Bool
        var generation: UInt64
    }

    // @unchecked Sendable: toàn bộ state mutable nằm trong OSAllocatedUnfairLock,
    // không có truy cập nào đi vòng qua lock.
    private let state: OSAllocatedUnfairLock<State>
    private let time: any MonotonicTimeSource

    public init(
        fps: FPS = .default,
        speed: Double = 1,
        timeSource: any MonotonicTimeSource = SystemMonotonicTimeSource()
    ) {
        self.time = timeSource
        self.state = OSAllocatedUnfairLock(initialState: State(
            anchorFrame: 0,
            anchorNanos: timeSource.nowNanos(),
            fps: fps,
            speed: Self.validSpeed(speed),
            isPlaying: false,
            generation: 0
        ))
    }

    // MARK: - Đọc

    public func currentFrame() -> Double {
        state.withLock { s in
            Self.frame(for: s, at: time.nowNanos())
        }
    }

    public var isPlaying: Bool {
        state.withLock { $0.isPlaying }
    }

    public var fps: FPS {
        state.withLock { $0.fps }
    }

    public var speed: Double {
        state.withLock { $0.speed }
    }

    public var generation: UInt64 {
        state.withLock { $0.generation }
    }

    public func snapshot() -> TimecodeSnapshot {
        state.withLock { s in
            TimecodeSnapshot(
                frame: Self.frame(for: s, at: time.nowNanos()),
                fps: s.fps,
                speed: s.speed,
                isPlaying: s.isPlaying,
                generation: s.generation
            )
        }
    }

    // MARK: - Điều khiển

    public func play() {
        state.withLock { s in
            guard !s.isPlaying else { return }
            s.anchorFrame = Self.frame(for: s, at: time.nowNanos())
            s.anchorNanos = time.nowNanos()
            s.isPlaying = true
            s.generation &+= 1
        }
    }

    public func pause() {
        state.withLock { s in
            guard s.isPlaying else { return }
            s.anchorFrame = Self.frame(for: s, at: time.nowNanos())
            s.anchorNanos = time.nowNanos()
            s.isPlaying = false
            s.generation &+= 1
        }
    }

    /// Dừng và đặt về frame chỉ định (mặc định 0).
    public func stop(at frame: Double = 0) {
        state.withLock { s in
            s.anchorFrame = Self.sanitized(frame)
            s.anchorNanos = time.nowNanos()
            s.isPlaying = false
            s.generation &+= 1
        }
    }

    /// Seek không làm thay đổi trạng thái play/pause. Nếu đang play, clock chạy tiếp từ frame mới.
    public func seek(to frame: Double) {
        state.withLock { s in
            s.anchorFrame = Self.sanitized(frame)
            s.anchorNanos = time.nowNanos()
            s.generation &+= 1
        }
    }

    /// Re-anchor tuyệt đối — dùng khi audio clock cung cấp vị trí chính xác.
    /// Không reset về 0, không đổi trạng thái play.
    public func anchor(to frame: Double) {
        seek(to: frame)
    }

    /// Đổi speed nhưng giữ nguyên frame hiện tại (không nhảy).
    public func setSpeed(_ newSpeed: Double) {
        state.withLock { s in
            let now = time.nowNanos()
            let current = Self.frame(for: s, at: now)
            s.anchorFrame = current
            s.anchorNanos = now
            s.speed = Self.validSpeed(newSpeed)
            s.generation &+= 1
        }
    }

    /// Đổi fps nhưng giữ nguyên VỊ TRÍ THỜI GIAN (giây), để đổi 30 -> 60 không nhảy playhead.
    public func setFPS(_ newFPS: FPS) {
        state.withLock { s in
            let now = time.nowNanos()
            let current = Self.frame(for: s, at: now)
            let seconds = current / s.fps.value
            s.anchorFrame = seconds * newFPS.value
            s.anchorNanos = now
            s.fps = newFPS
            s.generation &+= 1
        }
    }

    // MARK: - Nội bộ

    /// NaN/infinity từ seek rác (parse chuỗi, chia 0, .infinity khi hết nội dung)
    /// phải bị chặn tại đây. `Int(NaN)` trap và làm sập app giữa show.
    private static func sanitized(_ frame: Double) -> Double {
        guard frame.isFinite else { return 0 }
        return max(0, frame)
    }

    private static func validSpeed(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return 1 }
        return min(max(value, 0.1), 4.0)
    }

    private static func frame(for s: State, at nowNanos: UInt64) -> Double {
        guard s.isPlaying else { return s.anchorFrame }
        // nowNanos < anchorNanos chỉ xảy ra khi đồng hồ bị reset; trả anchor thay vì frame âm.
        guard nowNanos > s.anchorNanos else { return s.anchorFrame }
        let elapsed = Double(nowNanos - s.anchorNanos) / 1_000_000_000
        return s.anchorFrame + elapsed * s.fps.value * s.speed
    }
}

/// Ảnh chụp trạng thái timecode tại một thời điểm. UI chỉ được đọc cái này.
public struct TimecodeSnapshot: Sendable, Equatable {
    public var frame: Double
    public var fps: FPS
    public var speed: Double
    public var isPlaying: Bool
    public var generation: UInt64

    public init(frame: Double, fps: FPS, speed: Double, isPlaying: Bool, generation: UInt64) {
        self.frame = frame
        self.fps = fps
        self.speed = speed
        self.isPlaying = isPlaying
        self.generation = generation
    }

    public var timecode: String { FrameMath.timecodeString(frame: frame, fps: fps) }

    public var seconds: Double { FrameMath.framesToSeconds(frame, fps: fps) }
}

import Foundation

/// Nguồn thời gian monotonic. KHÔNG dùng `Date()` cho timecode.
/// `DispatchTime.uptimeNanoseconds` không nhảy khi đổi giờ hệ thống và không chạy trong lúc máy ngủ.
public protocol MonotonicTimeSource: Sendable {
    func nowNanos() -> UInt64
}

public struct SystemMonotonicTimeSource: MonotonicTimeSource {
    public init() {}

    public func nowNanos() -> UInt64 {
        DispatchTime.now().uptimeNanoseconds
    }
}

/// Nguồn thời gian điều khiển được, chỉ dùng cho test.
public final class ManualTimeSource: MonotonicTimeSource, @unchecked Sendable {
    private let lock = NSLock()
    private var nanos: UInt64

    public init(startNanos: UInt64 = 1_000_000_000) {
        self.nanos = startNanos
    }

    public func nowNanos() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return nanos
    }

    public func advance(seconds: Double) {
        lock.lock()
        defer { lock.unlock() }
        nanos &+= UInt64(max(0, seconds) * 1_000_000_000)
    }

    public func set(nanos value: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        nanos = value
    }
}

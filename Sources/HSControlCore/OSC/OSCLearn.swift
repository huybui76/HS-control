import Foundation

/// Quan sát OSC đang về để gán địa chỉ cho cue/pad — nhưng CHỈ với lệnh quan trọng.
///
/// Vấn đề của bản cũ: học mọi telemetry (`/position`, `/values`, `/speed`…), nên pad bị gán
/// vào một address nhiễu và không bao giờ hoạt động ổn định.
///
/// Ở đây: chỉ address thoả `isLearnable` mới được đưa vào "gần nhất".
/// Telemetry bị bỏ qua hoàn toàn.
public final class OSCLearn: @unchecked Sendable {

    public struct Observation: Sendable, Equatable {
        public var address: String
        public var args: [OSCArg]
        public var timestampNanos: UInt64
    }

    private let lock = NSLock()
    private var latest: Observation?
    private var enabled = false

    public init() {}

    /// Learn chỉ hoạt động khi user bật — không bật ngầm.
    public func setEnabled(_ value: Bool) {
        lock.lock()
        defer { lock.unlock() }
        enabled = value
    }

    public var isEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return enabled
    }

    /// Trả về true nếu observation được ghi nhận làm ứng viên học.
    @discardableResult
    public func observe(address: String, args: [OSCArg], timestampNanos: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard enabled else { return false }
        guard Self.isLearnable(address) else { return false }
        latest = Observation(address: address, args: args, timestampNanos: timestampNanos)
        return true
    }

    public func lastObservation() -> Observation? {
        lock.lock()
        defer { lock.unlock() }
        return latest
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        latest = nil
    }

    /// Các address đáng học. Telemetry bị loại tuyệt đối.
    public static func isLearnable(_ address: String) -> Bool {
        if OSCFilter.isNoise(address) { return false }
        if OSCFilter.isBlockedAddress(address) { return false }
        let lower = address.lowercased()
        // /connect là address quan trọng nhất — luôn học.
        if lower.hasSuffix("/connect") { return true }
        // Các lệnh điều khiển clip/cột khác cũng đáng học.
        let learnableSuffixes = ["/connect", "/select", "/open", "/trigger", "/clear", "/active"]
        return learnableSuffixes.contains { lower.hasSuffix($0) }
    }
}

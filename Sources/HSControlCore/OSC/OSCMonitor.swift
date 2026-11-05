import Foundation

/// Dữ liệu hiển thị của Monitor. Bộ nhớ có CAP CỨNG — không bao giờ tăng vô hạn.
///
/// Bản Electron từng phình RSS vì giữ mọi packet/object. Ở đây:
/// - mảng vòng cố định theo `maxRows`,
/// - không giữ String mới nếu trùng address,
/// - chỉ nhận dữ liệu khi monitor đang bật.
public final class OSCMonitor: @unchecked Sendable {

    public struct Row: Identifiable, Sendable, Equatable {
        public let id: UInt64
        public var address: String
        public var argsText: String
        /// Args gốc — nút "+" tạo cue phải dùng đúng giá trị này, không parse lại text.
        public var args: [OSCArg]
        public var source: String
        public var isOutgoing: Bool
        public var timestampNanos: UInt64
    }

    public struct Stats: Sendable, Equatable {
        public var received: UInt64 = 0
        public var sent: UInt64 = 0
        public var dropped: UInt64 = 0
    }

    public static let defaultMaxRows = 300

    private let lock = NSLock()
    private let maxRows: Int
    private var rows: [Row] = []
    private var store: [Row] = []
    private var nextID: UInt64 = 1
    private var paused = false
    private var enabled = false
    private var filterText = ""
    private var stats = Stats()

    public init(maxRows: Int = OSCMonitor.defaultMaxRows) {
        self.maxRows = max(16, maxRows)
        store.reserveCapacity(self.maxRows)
    }

    public var isEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return enabled
    }

    public var isPaused: Bool {
        lock.lock()
        defer { lock.unlock() }
        return paused
    }

    public func setEnabled(_ value: Bool) {
        lock.lock()
        defer { lock.unlock() }
        enabled = value
        if !value { store.removeAll(keepingCapacity: true) }
    }

    public func setPaused(_ value: Bool) {
        lock.lock()
        defer { lock.unlock() }
        paused = value
    }

    public func setFilter(_ text: String) {
        lock.lock()
        defer { lock.unlock() }
        filterText = text.lowercased()
    }

    public func recordIncoming(_ message: OSCMessage, source: String, timestampNanos: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        guard enabled, !paused else { return }
        stats.received &+= 1
        appendLocked(Row(
            id: nextID,
            address: message.address,
            argsText: message.args.displayText,
            args: message.args,
            source: source,
            isOutgoing: false,
            timestampNanos: timestampNanos
        ))
        nextID &+= 1
    }

    public func recordOutgoing(_ message: OSCMessage, targetName: String, timestampNanos: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        guard enabled, !paused else { return }
        stats.sent &+= 1
        appendLocked(Row(
            id: nextID,
            address: message.address,
            argsText: message.args.displayText,
            args: message.args,
            source: targetName,
            isOutgoing: true,
            timestampNanos: timestampNanos
        ))
        nextID &+= 1
    }

    public func snapshot() -> [Row] {
        lock.lock()
        defer { lock.unlock() }
        guard !filterText.isEmpty else { return store }
        return store.filter {
            $0.address.lowercased().contains(filterText) || $0.argsText.lowercased().contains(filterText)
        }
    }

    public func currentStats() -> Stats {
        lock.lock()
        defer { lock.unlock() }
        return stats
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        store.removeAll(keepingCapacity: true)
    }

    /// Mảng vòng: ghi đè dòng cũ nhất, không cấp phát thêm.
    private func appendLocked(_ row: Row) {
        if store.count < maxRows {
            store.append(row)
        } else {
            store.removeFirst()
            store.append(row)
            stats.dropped &+= 1
        }
    }
}

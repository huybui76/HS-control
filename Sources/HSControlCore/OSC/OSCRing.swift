import Foundation

/// Vòng đệm OSC có giới hạn cứng. Không tạo object cho mỗi message.
///
/// Ngân sách bộ nhớ: capacity slot cố định, hai mảng Float32/Float64.
/// Tương đương OscRing của bản Electron nhưng không phụ thuộc JS heap.
public final class OSCRing: @unchecked Sendable {

    public struct Entry: Sendable, Equatable {
        public var timestampNanos: UInt64
        public var value: Float
        public var addressID: UInt16
        public var kind: UInt8
    }

    public let capacity: Int

    private var timestamps: [UInt64]
    private var values: [Float]
    private var addressIDs: [UInt16]
    private var kinds: [UInt8]
    private var used: [Bool]
    private var head = 0
    private var count = 0

    private var ids: [String: UInt16] = [:]
    private var names: [UInt16: String] = [:]
    private var nextID: UInt16 = 1

    private let lock = NSLock()

    public private(set) var dropped: UInt64 = 0
    public private(set) var overflowed: UInt64 = 0

    public static let maxAddresses = 4096
    public static let defaultCapacity = 16_384

    public init(capacity: Int = OSCRing.defaultCapacity) {
        self.capacity = max(1, capacity)
        timestamps = [UInt64](repeating: 0, count: self.capacity)
        values = [Float](repeating: 0, count: self.capacity)
        addressIDs = [UInt16](repeating: 0, count: self.capacity)
        kinds = [UInt8](repeating: 0, count: self.capacity)
        used = [Bool](repeating: false, count: self.capacity)
    }

    @discardableResult
    public func push(address: String, value: Float, timestampNanos: UInt64, kind: UInt8 = 0) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let id = internLocked(address) else {
            idOverflow()
            return false
        }
        timestamps[head] = timestampNanos
        values[head] = value
        addressIDs[head] = id
        kinds[head] = kind
        used[head] = true
        head = (head + 1) % capacity
        if count < capacity {
            count += 1
        } else {
            overflowed &+= 1
        }
        return true
    }

    /// Lấy `limit` entry mới nhất, cũ -> mới.
    public func snapshot(limit: Int = 256) -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        let take = min(max(0, limit), count)
        guard take > 0 else { return [] }
        var result: [Entry] = []
        result.reserveCapacity(take)
        let start = (head - take + capacity) % capacity
        for offset in 0..<take {
            let index = (start + offset) % capacity
            guard used[index] else { continue }
            result.append(Entry(
                timestampNanos: timestamps[index],
                value: values[index],
                addressID: addressIDs[index],
                kind: kinds[index]
            ))
        }
        return result
    }

    /// Tra address từ id — tránh giữ String trong hot path.
    public func address(for id: UInt16) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return names[id]
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        head = 0
        count = 0
        used = [Bool](repeating: false, count: capacity)
    }

    public var storedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    private func internLocked(_ address: String) -> UInt16? {
        if let existing = ids[address] { return existing }
        guard ids.count < Self.maxAddresses else { return nil }
        let id = nextID
        nextID &+= 1
        ids[address] = id
        names[id] = address
        return id
    }

    private func idOverflow() {
        dropped &+= 1
    }
}

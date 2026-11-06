import Foundation

/// Verify HAI CHIỀU cho target OSC.
///
/// Bản Electron coi "RX counter tăng" là verified — SAI: một telemetry ngẫu nhiên cũng làm tăng counter.
/// Ở đây dùng transaction có token:
///   gửi /hs/verify [token]  ->  chờ /hs/verify/reply [token]  ->  mới verified = true.
/// Timeout 500 ms. Không có phản hồi đúng token = không verified.
public actor OSCVerify {

    public static let verifyAddress = "/hs/verify"
    public static let replyAddress = "/hs/verify/reply"
    public static let timeoutNanos: UInt64 = 500_000_000

    public struct Result: Sendable, Equatable {
        public var targetID: UUID
        public var verified: Bool
        public var reason: String
        public var roundTripMilliseconds: Double?
    }

    private struct Pending {
        var token: String
        var targetID: UUID
        var continuation: CheckedContinuation<Result, Never>
        var startedNanos: UInt64
        var timeoutTask: Task<Void, Never>?
    }

    private var pendingByToken: [String: Pending] = [:]
    private let time: any MonotonicTimeSource

    public init(timeSource: any MonotonicTimeSource = SystemMonotonicTimeSource()) {
        self.time = timeSource
    }

    /// Gọi khi nhận OSC. Chỉ message có token khớp mới được coi là phản hồi verify.
    public func handleIncoming(_ message: OSCMessage) {
        guard message.address == Self.replyAddress else { return }
        guard let token = Self.token(from: message) else { return }
        guard let entry = pendingByToken.removeValue(forKey: token) else { return }
        entry.timeoutTask?.cancel()
        let elapsed = Double(time.nowNanos() - entry.startedNanos) / 1_000_000
        entry.continuation.resume(returning: Result(
            targetID: entry.targetID,
            verified: true,
            reason: "OK",
            roundTripMilliseconds: elapsed
        ))
    }

    /// Gửi challenge rồi chờ reply. Caller truyền closure gửi để actor này không phụ thuộc OSCSender.
    public func verify(
        target: OSCTarget,
        timeout: Duration = .milliseconds(500),
        sender: @Sendable (OSCMessage, OSCTarget) -> Void
    ) async -> Result {
        let token = UUID().uuidString
        let started = time.nowNanos()

        return await withCheckedContinuation { continuation in
            let timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                await self?.timeout(token: token)
            }
            pendingByToken[token] = Pending(
                token: token,
                targetID: target.id,
                continuation: continuation,
                startedNanos: started,
                timeoutTask: timeoutTask
            )
            sender(OSCMessage(address: Self.verifyAddress, args: [.string(token)]), target)
        }
    }

    /// Huỷ toàn bộ giao dịch đang chờ (khi target bị xoá hoặc app thoát).
    public func cancelAll() {
        let entries = pendingByToken
        pendingByToken.removeAll()
        for (_, entry) in entries {
            entry.timeoutTask?.cancel()
            entry.continuation.resume(returning: Result(
                targetID: entry.targetID,
                verified: false,
                reason: "cancelled",
                roundTripMilliseconds: nil
            ))
        }
    }

    private func timeout(token: String) {
        guard let entry = pendingByToken.removeValue(forKey: token) else { return }
        entry.continuation.resume(returning: Result(
            targetID: entry.targetID,
            verified: false,
            reason: "timeout",
            roundTripMilliseconds: nil
        ))
    }

    private static func token(from message: OSCMessage) -> String? {
        for arg in message.args {
            if case .string(let value) = arg { return value }
        }
        return nil
    }
}

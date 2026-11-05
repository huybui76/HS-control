import Testing
import Foundation
@testable import HSControlCore

/// Test transaction verify: chỉ verified khi nhận đúng token, timeout thì không.
@Suite("OSC verify", .serialized)
struct OSCVerifyTests {

    @Test("Nhận đúng token -> verified")
    func verifiesOnMatchingToken() async {
        let verifier = OSCVerify()
        let target = OSCTarget(name: "Machine 1", host: "127.0.0.1", port: 7001)
        let tokenBox = TokenBox()

        async let result = verifier.verify(target: target, timeout: .milliseconds(800)) { message, _ in
            // Giả lập target trả lời: đọc token từ challenge rồi reply.
            if case .string(let token) = message.args.first {
                tokenBox.set(token)
            }
        }

        // Đợi challenge được gửi.
        for _ in 0..<50 where tokenBox.value == nil {
            try? await Task.sleep(for: .milliseconds(10))
        }
        if let token = tokenBox.value {
            await verifier.handleIncoming(OSCMessage(
                address: OSCVerify.replyAddress,
                args: [.string(token)]
            ))
        }

        let value = await result
        #expect(value.verified)
        #expect(value.reason == "OK")
    }

    @Test("Không có reply -> timeout, không verified")
    func timesOut() async {
        let verifier = OSCVerify()
        let target = OSCTarget(name: "Machine 2", host: "127.0.0.1", port: 7001)
        let result = await verifier.verify(target: target, timeout: .milliseconds(120)) { _, _ in }
        #expect(!result.verified)
        #expect(result.reason == "timeout")
    }

    @Test("Telemetry có address khác không được tính là reply")
    func unrelatedMessageIgnored() async {
        let verifier = OSCVerify()
        let target = OSCTarget(name: "Machine 3", host: "127.0.0.1", port: 7001)

        async let result = verifier.verify(target: target, timeout: .milliseconds(150)) { _, _ in }

        // Resolume bắn telemetry liên tục — không được coi là xác thực.
        for _ in 0..<5 {
            await verifier.handleIncoming(OSCMessage(
                address: "/composition/layers/1/clips/1/connect",
                args: [.string("random")]
            ))
            try? await Task.sleep(for: .milliseconds(10))
        }

        let value = await result
        #expect(!value.verified)
    }

    @Test("Token sai không được chấp nhận")
    func wrongTokenRejected() async {
        let verifier = OSCVerify()
        let target = OSCTarget(name: "Machine 4", host: "127.0.0.1", port: 7001)

        async let result = verifier.verify(target: target, timeout: .milliseconds(150)) { _, _ in }
        try? await Task.sleep(for: .milliseconds(20))
        await verifier.handleIncoming(OSCMessage(
            address: OSCVerify.replyAddress,
            args: [.string("not-the-token")]
        ))

        let value = await result
        #expect(!value.verified)
    }

    @Test("cancelAll giải phóng mọi giao dịch đang chờ")
    func cancelAllReleases() async {
        let verifier = OSCVerify()
        let target = OSCTarget(name: "Machine 5", host: "127.0.0.1", port: 7001)

        async let result = verifier.verify(target: target, timeout: .seconds(5)) { _, _ in }
        try? await Task.sleep(for: .milliseconds(30))
        await verifier.cancelAll()

        let value = await result
        #expect(!value.verified)
        #expect(value.reason == "cancelled")
    }
}

final class TokenBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: String?

    var value: String? {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func set(_ value: String) {
        lock.lock()
        defer { lock.unlock() }
        storage = value
    }
}

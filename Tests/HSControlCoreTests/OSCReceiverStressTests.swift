import Testing
import Foundation
import Darwin
@testable import HSControlCore

/// Stress OSC thật qua UDP loopback: 10.000 packet / 5 giây.
/// Kiểm tra cả đường "gate tắt" (không decode) và "gate bật".
@Suite("OSC receiver stress", .serialized)
struct OSCReceiverStressTests {

    private func sendDatagrams(_ payloads: [Data], port: UInt16) throws {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        #expect(fd >= 0)
        defer { close(fd) }

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")

        for payload in payloads {
            let status = payload.withUnsafeBytes { buffer -> Int in
                withUnsafePointer(to: &address) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                        sendto(fd, buffer.baseAddress, buffer.count, 0, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            if status < 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
    }

    private func freePort() -> UInt16 {
        // Port cao ngẫu nhiên để không đụng app đang chạy.
        UInt16.random(in: 40_000...60_000)
    }

    @Test("Gate tắt: 10k packet không decode")
    func gateOffDoesNotDecode() throws {
        let port = freePort()
        let receiver = OSCReceiver()
        receiver.setDecodeEnabled(false)
        let decodedCount = AtomicCounter()
        receiver.setHandlers(message: { _, _ in decodedCount.increment() }, raw: nil)
        try receiver.start(port: port)
        defer { receiver.stop() }

        let message = OSCMessage(address: "/composition/layers/1/clips/1/connect", args: [.int(1)])
        let payload = try OSCEncoder.encode(message)
        // 10.000 packet.
        let payloads = Array(repeating: payload, count: 10_000)

        let start = Date()
        try sendDatagrams(payloads, port: port)
        // Chờ receiver xử lý hết.
        var waited = 0
        while receiver.stats().packets < 10_000, waited < 5_000 {
            Thread.sleep(forTimeInterval: 0.01)
            waited += 10
        }
        let elapsed = Date().timeIntervalSince(start)
        let stats = receiver.stats()

        #expect(stats.packets == 10_000, "packets=\(stats.packets)")
        #expect(stats.decoded == 0, "Gate tắt không được decode")
        #expect(decodedCount.value == 0)
        #expect(elapsed < 5.0, "elapsed=\(elapsed)")
    }

    @Test("Gate bật: decode đủ message, không rò rỉ")
    func gateOnDecodes() throws {
        let port = freePort()
        let receiver = OSCReceiver()
        receiver.setDecodeEnabled(true)
        let decodedCount = AtomicCounter()
        receiver.setHandlers(message: { _, _ in decodedCount.increment() }, raw: nil)
        try receiver.start(port: port)
        defer { receiver.stop() }

        let payload = try OSCEncoder.encode(OSCMessage(
            address: "/composition/layers/1/clips/1/connect",
            args: [.int(1)]
        ))
        let payloads = Array(repeating: payload, count: 10_000)

        let start = Date()
        try sendDatagrams(payloads, port: port)
        var waited = 0
        while decodedCount.value < 10_000, waited < 5_000 {
            Thread.sleep(forTimeInterval: 0.01)
            waited += 10
        }
        let elapsed = Date().timeIntervalSince(start)

        #expect(decodedCount.value == 10_000, "decoded=\(decodedCount.value)")
        #expect(elapsed < 5.0, "elapsed=\(elapsed)")
        #expect(receiver.stats().dropped == 0)
    }

    @Test("Packet rác không làm sập receiver")
    func garbagePackets() throws {
        let port = freePort()
        let receiver = OSCReceiver()
        receiver.setDecodeEnabled(true)
        let decodedCount = AtomicCounter()
        receiver.setHandlers(message: { _, _ in decodedCount.increment() }, raw: nil)
        try receiver.start(port: port)
        defer { receiver.stop() }

        var payloads: [Data] = []
        for index in 0..<500 {
            payloads.append(Data(repeating: UInt8(index % 251), count: index % 300 + 1))
        }
        try sendDatagrams(payloads, port: port)

        var waited = 0
        while receiver.stats().packets < UInt64(payloads.count), waited < 3_000 {
            Thread.sleep(forTimeInterval: 0.01)
            waited += 10
        }
        // Không được crash; message hợp lệ = 0.
        #expect(receiver.stats().packets == UInt64(payloads.count))
        #expect(decodedCount.value == 0)
    }
}

/// Đếm an toàn giữa callback của receiver và test thread.
final class AtomicCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        defer { lock.unlock() }
        count += 1
    }
}

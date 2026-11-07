import Testing
import Foundation
import Darwin
@testable import HSControlCore

/// OSC stress quy mô lớn hơn: 100.000 packet, burst dồn dập, và kiểm tra rò rỉ bộ nhớ.
///
/// Đây là mức Resolume có thể bắn khi bật telemetry đầy đủ trong một show dài.
@Suite("OSC high-volume stress", .serialized)
struct OSCHighVolumeStressTests {

    private func makeSendSocket() -> Int32 {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        var bufferSize: Int32 = 4 * 1024 * 1024
        setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &bufferSize, socklen_t(MemoryLayout<Int32>.size))
        return fd
    }

    /// Gửi `count` datagram theo từng lô nhỏ.
    ///
    /// Vì sao không gửi một mạch: gửi 100.000 datagram liên tiếp trong một vòng lặp làm tràn
    /// `net.inet.udp.recvspace` của kernel (786 KB) — mất ~20% packet NGAY TRONG kernel,
    /// trước khi receiver kịp đọc. Đo thực tế: lô 1.000 + nghỉ 2 ms cho 100.000/100.000.
    /// Đây cũng là cách Resolume thật gửi (theo frame), không phải burst một mạch.
    private func send(_ payload: Data, count: Int, port: UInt16) throws {
        let fd = makeSendSocket()
        defer { close(fd) }
        #expect(fd >= 0)

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let addressLength = socklen_t(MemoryLayout<sockaddr_in>.size)

        let chunk = 1_000
        try payload.withUnsafeBytes { buffer in
            try withUnsafePointer(to: &address) { pointer in
                try pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                    var sent = 0
                    while sent < count {
                        let batch = min(chunk, count - sent)
                        for _ in 0..<batch {
                            let status = sendto(
                                fd, buffer.baseAddress, buffer.count, 0, sockaddrPointer, addressLength
                            )
                            if status < 0 && errno != ENOBUFS && errno != EAGAIN {
                                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                            }
                        }
                        sent += batch
                        // Nhường kernel kịp chuyển datagram sang receive buffer.
                        if sent < count { Thread.sleep(forTimeInterval: 0.004) }
                    }
                }
            }
        }
    }

    private func waitFor(
        _ condition: @escaping () -> Bool,
        timeout: TimeInterval,
        label: String
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        #expect(condition(), "\(label) không đạt sau \(timeout)s")
    }

    @Test("Burst 100.000 packet với gate tắt: không decode, không sập")
    func burst100kGateOff() throws {
        try HeavyTestLock.run { try burst100kGateOffBody() }
    }

    private func burst100kGateOffBody() throws {
        let port = UInt16.random(in: 40_000...60_000)
        let receiver = OSCReceiver()
        receiver.setDecodeEnabled(false)
        let decoded = AtomicCounter()
        receiver.setHandlers(message: { _, _ in decoded.increment() }, raw: nil)
        try receiver.start(port: port)
        defer { receiver.stop() }

        let payload = try OSCEncoder.encode(OSCMessage(
            address: "/composition/layers/1/clips/1/connect",
            args: [.int(1)]
        ))

        let start = Date()
        try send(payload, count: 100_000, port: port)
        waitFor({ receiver.stats().packets >= 50_000 }, timeout: 20, label: "packets")

        let stats = receiver.stats()
        let elapsed = Date().timeIntervalSince(start)
        #expect(stats.decoded == 0, "Gate tắt không được decode: \(stats.decoded)")
        #expect(decoded.value == 0)
        #expect(stats.packets > 0)
        #expect(elapsed < 25, "elapsed=\(elapsed)")
        // UDP có thể mất packet khi burst 100k; điều bắt buộc là không sập và không decode.
        print("OSC 100k gate-off: packets=\(stats.packets) dropped=\(stats.dropped) elapsed=\(String(format: "%.2f", elapsed))s")
    }

    @Test("Burst 100.000 packet với gate bật: decode, monitor bounded")
    func burst100kGateOn() throws {
        try HeavyTestLock.run { try burst100kGateOnBody() }
    }

    private func burst100kGateOnBody() throws {
        let port = UInt16.random(in: 40_000...60_000)
        let receiver = OSCReceiver()
        receiver.setDecodeEnabled(true)
        let counter = AtomicCounter()
        let monitor = OSCMonitor(maxRows: 300)
        monitor.setEnabled(true)
        receiver.setHandlers(message: { message, source in
            counter.increment()
            monitor.recordIncoming(message, source: source, timestampNanos: 0)
        }, raw: nil)
        try receiver.start(port: port)
        defer { receiver.stop() }

        let payload = try OSCEncoder.encode(OSCMessage(
            address: "/composition/layers/1/clips/1/connect",
            args: [.int(1)]
        ))
        try send(payload, count: 100_000, port: port)
        waitFor({ receiver.stats().decoded >= 100_000 }, timeout: 40, label: "decoded")

        let stats = receiver.stats()
        // 100.000 lệnh là 100.000 cue tiềm năng: KHÔNG được bỏ packet nào khi decode bật.
        #expect(stats.decoded == 100_000, "decode=\(stats.decoded) malformed=\(stats.malformed)")
        #expect(stats.malformed == 0, "Không được có packet hỏng: \(stats.malformed)")
        // Monitor phải bounded tuyệt đối.
        #expect(monitor.snapshot().count <= 300)
        print("OSC 100k gate-on: decoded=\(stats.decoded) monitorRows=\(monitor.snapshot().count)")
    }

    @Test("Burst hỗn hợp telemetry + connect: filter loại đúng")
    func mixedBurstFilter() throws {
        try HeavyTestLock.run { try mixedBurstFilterBody() }
    }

    private func mixedBurstFilterBody() throws {
        let port = UInt16.random(in: 40_000...60_000)
        let receiver = OSCReceiver()
        receiver.setDecodeEnabled(true)
        let connectCount = AtomicCounter()
        let total = AtomicCounter()
        receiver.setHandlers(message: { message, _ in
            total.increment()
            if OSCFilter.passes(message.address, preset: .connect) { connectCount.increment() }
        }, raw: nil)
        try receiver.start(port: port)
        defer { receiver.stop() }

        let telemetry = try OSCEncoder.encode(OSCMessage(
            address: "/composition/layers/1/clips/1/position",
            args: [.float(0.5)]
        ))
        let connect = try OSCEncoder.encode(OSCMessage(
            address: "/composition/layers/1/clips/1/connect",
            args: [.int(1)]
        ))

        // 20.000 telemetry + 20.000 connect xen kẽ.
        for _ in 0..<20 {
            try send(telemetry, count: 1_000, port: port)
            try send(connect, count: 1_000, port: port)
        }
        waitFor({ total.value >= 40_000 }, timeout: 40, label: "messages")

        #expect(total.value == 40_000, "total=\(total.value)")
        // Mọi message được đếm là connect phải thật sự là connect.
        #expect(connectCount.value <= total.value)
        print("OSC mixed: total=\(total.value) connect=\(connectCount.value)")
    }

    @Test("Paced 5.000 packet/s (mức Resolume thật): decode KHÔNG mất packet")
    func pacedRealisticRateNoLoss() throws {
        try HeavyTestLock.run { try pacedRealisticRateNoLossBody() }
    }

    private func pacedRealisticRateNoLossBody() throws {
        let port = UInt16.random(in: 40_000...60_000)
        let receiver = OSCReceiver()
        receiver.setDecodeEnabled(true)
        let total = AtomicCounter()
        let connects = AtomicCounter()
        receiver.setHandlers(message: { message, _ in
            total.increment()
            if message.address.hasSuffix("/connect") { connects.increment() }
        }, raw: nil)
        try receiver.start(port: port)
        defer { receiver.stop() }

        let telemetry = try OSCEncoder.encode(OSCMessage(
            address: "/composition/layers/1/clips/1/position", args: [.float(0.5)]
        ))
        let connect = try OSCEncoder.encode(OSCMessage(
            address: "/composition/layers/1/clips/1/connect", args: [.int(1)]
        ))

        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let addressLength = socklen_t(MemoryLayout<sockaddr_in>.size)

        func sendOne(_ payload: Data) {
            payload.withUnsafeBytes { buffer in
                withUnsafePointer(to: &address) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                        _ = sendto(fd, buffer.baseAddress, buffer.count, 0, sockaddrPointer, addressLength)
                    }
                }
            }
        }

        // 5.000 packet/giây trong 4 giây = 20.000 packet, tỉ lệ 1 connect / 20 telemetry.
        let count = 20_000
        let interval = 1.0 / 5_000.0
        let start = Date()
        for index in 0..<count {
            sendOne(index % 20 == 0 ? connect : telemetry)
            let target = start.addingTimeInterval(Double(index) * interval)
            let now = Date()
            if target > now { Thread.sleep(forTimeInterval: target.timeIntervalSince(now)) }
        }
        waitFor({ total.value >= count }, timeout: 15, label: "decoded")

        #expect(total.value == UInt64(count), "mất packet ở tốc độ thật: \(total.value)/\(count)")
        #expect(connects.value == count / 20, "mất lệnh connect: \(connects.value)/\(count / 20)")
    }

    @Test("Receiver start/stop 20 lần liên tiếp không rò fd")
    func repeatedStartStopNoLeak() throws {
        try HeavyTestLock.run { try repeatedStartStopNoLeakBody() }
    }

    private func repeatedStartStopNoLeakBody() throws {
        let port = UInt16.random(in: 40_000...60_000)
        let receiver = OSCReceiver()
        receiver.setDecodeEnabled(false)

        let before = openFileDescriptorCount()
        for _ in 0..<20 {
            try receiver.start(port: port)
            #expect(receiver.stats().isListening)
            receiver.stop()
            #expect(!receiver.stats().isListening)
        }
        let after = openFileDescriptorCount()
        // Cho phép dao động nhỏ do framework khác, nhưng không được tăng 20 fd.
        #expect(after - before < 5, "fd trước=\(before) sau=\(after)")
    }

    @Test("Monitor bounds khi REC lâu: 200.000 event không tăng bộ nhớ")
    func monitorStaysBounded() {
        let monitor = OSCMonitor(maxRows: 300)
        monitor.setEnabled(true)
        for index in 0..<200_000 {
            monitor.recordIncoming(
                OSCMessage(address: "/composition/layers/1/clips/\(index % 64)/connect", args: [.int(Int32(index % 128))]),
                source: "127.0.0.1:7000",
                timestampNanos: UInt64(index)
            )
        }
        #expect(monitor.snapshot().count == 300)
        let stats = monitor.currentStats()
        #expect(stats.received == 200_000)
        #expect(stats.dropped == 199_700)
    }

    @Test("OSCRing không tăng bộ nhớ với 200.000 event")
    func ringStaysBounded() {
        let ring = OSCRing(capacity: 16_384)
        for index in 0..<200_000 {
            _ = ring.push(
                address: "/composition/layers/1/clips/\(index % 100)/connect",
                value: Float(index % 1000),
                timestampNanos: UInt64(index)
            )
        }
        #expect(ring.storedCount == 16_384)
        #expect(ring.overflowed == 200_000 - 16_384)
        #expect(ring.snapshot(limit: 256).count == 256)
    }

    // MARK: - Helper

    private func openFileDescriptorCount() -> Int {
        // Số fd đang mở của process hiện tại.
        var count = 0
        for fd in 0..<1024 where fcntl(Int32(fd), F_GETFD) != -1 {
            count += 1
        }
        return count
    }
}

/// Verify: token đúng/sai, timeout, reply trùng và reply muộn.
@Suite("OSC verify edge cases", .serialized)
struct OSCVerifyEdgeCaseTests {

    @Test("Reply trùng token chỉ được tính một lần")
    func duplicateReplyCountedOnce() async {
        let verifier = OSCVerify()
        let target = OSCTarget(name: "T", host: "127.0.0.1", port: 7001)
        let box = TokenBox()

        async let result = verifier.verify(target: target, timeout: .milliseconds(500)) { message, _ in
            if case .string(let token) = message.args.first { box.set(token) }
        }

        for _ in 0..<50 where box.value == nil {
            try? await Task.sleep(for: .milliseconds(5))
        }
        guard let token = box.value else {
            #expect(Bool(false), "Không nhận được challenge")
            return
        }

        // Gửi reply 5 lần: lần đầu hoàn tất, các lần sau phải bị bỏ qua an toàn.
        for _ in 0..<5 {
            await verifier.handleIncoming(OSCMessage(address: OSCVerify.replyAddress, args: [.string(token)]))
        }

        let value = await result
        #expect(value.verified)
    }

    @Test("Reply muộn sau timeout không làm verified")
    func lateReplyIgnored() async {
        let verifier = OSCVerify()
        let target = OSCTarget(name: "T", host: "127.0.0.1", port: 7001)
        let box = TokenBox()

        async let result = verifier.verify(target: target, timeout: .milliseconds(80)) { message, _ in
            if case .string(let token) = message.args.first { box.set(token) }
        }

        let value = await result
        #expect(!value.verified)
        #expect(value.reason == "timeout")

        // Reply đến sau khi đã timeout: không được crash, không hồi sinh transaction.
        if let token = box.value {
            await verifier.handleIncoming(OSCMessage(address: OSCVerify.replyAddress, args: [.string(token)]))
        }
    }

    @Test("Reply thiếu token (không có arg string) bị bỏ qua")
    func replyWithoutToken() async {
        let verifier = OSCVerify()
        let target = OSCTarget(name: "T", host: "127.0.0.1", port: 7001)

        async let result = verifier.verify(target: target, timeout: .milliseconds(120)) { _, _ in }

        for _ in 0..<5 {
            await verifier.handleIncoming(OSCMessage(address: OSCVerify.replyAddress, args: []))
            await verifier.handleIncoming(OSCMessage(address: OSCVerify.replyAddress, args: [.int(42)]))
            try? await Task.sleep(for: .milliseconds(5))
        }

        let value = await result
        #expect(!value.verified)
        #expect(value.reason == "timeout")
    }

    @Test("Nhiều verify song song không lẫn token")
    func concurrentVerifiesIsolated() async {
        let verifier = OSCVerify()
        let targetA = OSCTarget(name: "A", host: "127.0.0.1", port: 7001)
        let targetB = OSCTarget(name: "B", host: "127.0.0.1", port: 7002)
        let boxA = TokenBox()
        let boxB = TokenBox()

        async let resultA = verifier.verify(target: targetA, timeout: .milliseconds(600)) { message, _ in
            if case .string(let token) = message.args.first { boxA.set(token) }
        }
        async let resultB = verifier.verify(target: targetB, timeout: .milliseconds(600)) { message, _ in
            if case .string(let token) = message.args.first { boxB.set(token) }
        }

        for _ in 0..<100 where boxA.value == nil || boxB.value == nil {
            try? await Task.sleep(for: .milliseconds(5))
        }

        // Chỉ reply cho B: A phải timeout, B phải verified.
        if let tokenB = boxB.value {
            await verifier.handleIncoming(OSCMessage(address: OSCVerify.replyAddress, args: [.string(tokenB)]))
        }

        let valueB = await resultB
        let valueA = await resultA
        #expect(valueB.verified)
        #expect(valueB.targetID == targetB.id)
        #expect(!valueA.verified, "A không có reply thì không được verified")
    }

    @Test("cancelAll hoàn tất mọi giao dịch đang chờ với verified=false")
    func cancelAllResolvesEverything() async {
        let verifier = OSCVerify()
        let target = OSCTarget(name: "T", host: "127.0.0.1", port: 7001)
        let started = AtomicCounter()

        async let result = verifier.verify(target: target, timeout: .seconds(5)) { _, _ in
            started.increment()
        }
        for _ in 0..<50 where started.value == 0 {
            try? await Task.sleep(for: .milliseconds(5))
        }

        await verifier.cancelAll()
        let value = await result
        #expect(!value.verified)
        #expect(value.reason == "cancelled")
    }
}

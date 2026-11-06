import Testing
import Foundation
import Darwin
@testable import HSControlCore

// MARK: - §2 OSC packet correctness

/// Siết thêm phần codec mà test cũ chưa chặn: header bundle byte-by-byte,
/// timetag, bundle rỗng, fuzz cắt ở mọi độ dài, byte không phải UTF-8.
@Suite("AI2 codec hardening")
struct AI2CodecHardeningTests {

    @Test("Bundle header phải đúng 8 byte '#bundle\\0', timetag ở offset 8")
    func bundleHeaderExactBytes() throws {
        let message = OSCMessage(address: "/x", args: [.int(1)])
        let data = try OSCEncoder.encode(OSCBundle(timeTag: 1, messages: [message]))
        #expect(data.count >= 20)
        // 7 byte "#bundle" + 1 byte NUL.
        #expect(Array(data[0..<7]) == Array("#bundle".utf8))
        #expect(data[7] == 0)
        // Timetag big-endian tại offset 8.
        let timeTag = data[8..<16].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        #expect(timeTag == 1)
        // Size của message con tại offset 16.
        let size = data[16..<20].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        #expect(Int(size) > 0)
    }

    @Test("Timetag giữ nguyên qua round-trip")
    func timeTagRoundTrip() throws {
        let timeTag: UInt64 = 0x0102_0304_0506_0708
        let bundle = OSCBundle(timeTag: timeTag, messages: [OSCMessage(address: "/t", args: [])])
        let data = try OSCEncoder.encode(bundle)
        guard case .bundle(let decoded) = try OSCDecoder.decode(data) else {
            Issue.record("Phải decode thành bundle")
            return
        }
        #expect(decoded.timeTag == timeTag)
    }

    @Test("Bundle rỗng round-trip không crash")
    func emptyBundle() throws {
        let data = try OSCEncoder.encode(OSCBundle())
        guard case .bundle(let decoded) = try OSCDecoder.decode(data) else {
            Issue.record("Phải decode thành bundle")
            return
        }
        #expect(decoded.messages.isEmpty)
        #expect(decoded.bundles.isEmpty)
        #expect(decoded.flattened().isEmpty)
    }

    @Test("Cắt packet ở MỌI độ dài: không crash, không trap; decode được thì args là prefix gốc")
    func truncateFuzz() throws {
        let originalArgs: [OSCArg] = [
            .int(-7), .float(1.5), .string("việt"), .blob(Data([9, 8, 7, 6, 5])), .bool(true), .null
        ]
        let message = OSCMessage(address: "/composition/layers/1/clips/1/connect", args: originalArgs)
        let messageData = try OSCEncoder.encode(message)
        for length in 0..<messageData.count {
            // Prefix kết thúc đúng biên arg không-payload (T/N) là message ngắn hơn hợp lệ,
            // nên decode thành công là được phép — điều kiện cứng là KHÔNG crash/trap
            // và args phải là prefix gốc.
            if let decoded = try? OSCDecoder.decode(messageData.prefix(length)),
               case .message(let decodedMessage) = decoded {
                #expect(decodedMessage.args.count <= originalArgs.count)
                #expect(Array(originalArgs.prefix(decodedMessage.args.count)) == decodedMessage.args)
            }
        }

        let bundleData = try OSCEncoder.encode(OSCBundle(
            timeTag: 7,
            messages: [message],
            bundles: [OSCBundle(messages: [OSCMessage(address: "/y", args: [.string("z")])])]
        ))
        for length in 0..<bundleData.count {
            if (try? OSCDecoder.decode(bundleData.prefix(length))) == nil {
                continue // throw là kết quả kỳ vọng cho phần lớn độ dài
            }
            // Nếu decode được phải không crash — đã qua dòng trên.
        }
    }

    @Test("Byte không phải UTF-8 trong address: không crash")
    func nonUTF8Address() {
        // "/\xFF\xFE\0" + ",\0\0\0": address chứa byte rác.
        let data = Data([0x2F, 0xFF, 0xFE, 0x00, 0x2C, 0x00, 0x00, 0x00])
        // Decode phải trả về (address lossy) hoặc throw — miễn không crash/trap.
        if let decoded = try? OSCDecoder.decode(data), case .message(let message) = decoded {
            #expect(message.address.isEmpty == false)
        }
    }

    @Test("Message thiếu type tag bị từ chối")
    func missingTypeTag() {
        // "/a\0\0" — address có padding nhưng không có type tag.
        let data = Data([0x2F, 0x61, 0x00, 0x00])
        #expect(throws: OSCError.self) {
            _ = try OSCDecoder.decode(data)
        }
    }

    @Test("Type tag không bắt đầu bằng ',' bị từ chối")
    func typeTagWithoutComma() {
        // "/a\0" + "i\0\0\0" + int: tag không có dấu phẩy.
        var data = Data([0x2F, 0x61, 0x00])
        data.append(contentsOf: [0x69, 0x00, 0x00, 0x00]) // "i\0\0\0"
        data.append(contentsOf: [0x00, 0x00, 0x00, 0x01]) // 1
        #expect(throws: OSCError.self) {
            _ = try OSCDecoder.decode(data)
        }
    }

    @Test("Bundle con lồng 2 cấp: flattened giữ đúng thứ tự phát")
    func nestedBundleOrder() throws {
        let bundle = OSCBundle(
            timeTag: 1,
            messages: [OSCMessage(address: "/first", args: [])],
            bundles: [OSCBundle(
                messages: [OSCMessage(address: "/second", args: [])],
                bundles: [OSCBundle(messages: [OSCMessage(address: "/third", args: [])])]
            )]
        )
        let data = try OSCEncoder.encode(bundle)
        guard case .bundle(let decoded) = try OSCDecoder.decode(data) else {
            Issue.record("Phải decode thành bundle")
            return
        }
        let flat = decoded.flattened()
        #expect(flat.map(\.address) == ["/first", "/second", "/third"])
    }
}

// MARK: - §3 + §4 OSC stress và performance gate

/// Gate tắt: receiver PHẢI chỉ đếm rồi bỏ — không decode, không malformed.
@Suite("AI2 receiver gate", .serialized)
struct AI2ReceiverGateTests {

    private func freePort() -> UInt16 { UInt16.random(in: 41_000...59_000) }

    private func sendMessages(_ count: Int, port: UInt16, payload: Data) throws {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        #expect(fd >= 0)
        defer { close(fd) }

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")

        for _ in 0..<count {
            _ = payload.withUnsafeBytes { buffer -> Int in
                withUnsafePointer(to: &address) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                        sendto(fd, buffer.baseAddress, buffer.count, 0, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }
    }

    /// Chờ receiver xử lý xong `count` packet, trả true nếu kịp trong timeout.
    private func waitPackets(_ count: UInt64, receiver: OSCReceiver, timeoutMs: Int) -> Bool {
        var waited = 0
        while receiver.stats().packets < count, waited < timeoutMs {
            Thread.sleep(forTimeInterval: 0.01)
            waited += 10
        }
        return receiver.stats().packets >= count
    }

    @Test("Gate TẮT + 10.000 packet: decoded=0, malformed=0, dropped=packets, không crash")
    func gateOffTenThousand() throws {
        let port = freePort()
        let receiver = OSCReceiver()
        receiver.setDecodeEnabled(false)
        try receiver.start(port: port)
        defer { receiver.stop() }

        let payload = try OSCEncoder.encode(OSCMessage(address: "/x/connect", args: [.int(1)]))
        try sendMessages(10_000, port: port, payload: payload)
        #expect(waitPackets(10_000, receiver: receiver, timeoutMs: 10_000))

        let stats = receiver.stats()
        #expect(stats.packets == 10_000, "packets=\(stats.packets)")
        #expect(stats.decoded == 0, "Gate tắt KHÔNG được decode: decoded=\(stats.decoded)")
        #expect(stats.malformed == 0)
        #expect(stats.dropped == 10_000, "dropped=\(stats.dropped)")
        #expect(stats.bytes > 0)
    }

    @Test("Gate BẬT + 10.000 packet burst: decode đủ, không malformed, không drop")
    func gateOnTenThousand() throws {
        let port = freePort()
        let receiver = OSCReceiver()
        receiver.setDecodeEnabled(true)
        try receiver.start(port: port)
        defer { receiver.stop() }

        let payload = try OSCEncoder.encode(OSCMessage(address: "/x/connect", args: [.int(1)]))
        try sendMessages(10_000, port: port, payload: payload)
        #expect(waitPackets(10_000, receiver: receiver, timeoutMs: 10_000))
        // Đợi decode hoàn tất nốt phần còn lại của drain.
        var waited = 0
        while receiver.stats().decoded < 10_000, waited < 5_000 {
            Thread.sleep(forTimeInterval: 0.01)
            waited += 10
        }

        let stats = receiver.stats()
        #expect(stats.packets == 10_000, "packets=\(stats.packets) — kernel drop là finding thật")
        #expect(stats.decoded == 10_000, "decoded=\(stats.decoded)")
        #expect(stats.malformed == 0)
        #expect(stats.dropped == 0)
    }

    @Test("Gate bật/tắt liên tục giữa dòng packet: không crash, counters nhất quán")
    func gateToggleMidStream() throws {
        let port = freePort()
        let receiver = OSCReceiver()
        try receiver.start(port: port)
        defer { receiver.stop() }

        let payload = try OSCEncoder.encode(OSCMessage(address: "/x/connect", args: [.int(1)]))
        for round in 0..<10 {
            receiver.setDecodeEnabled(round % 2 == 0)
            try sendMessages(500, port: port, payload: payload)
        }
        receiver.setDecodeEnabled(true)
        #expect(waitPackets(5_000, receiver: receiver, timeoutMs: 10_000))
        // Packet đã đếm nhưng decode có thể chưa xong (đếm trước, decode sau) —
        // chờ counters dừng hẳn rồi mới so tính nhất quán.
        var settled = 0
        while settled < 5_000 {
            let stats = receiver.stats()
            if stats.decoded + stats.dropped + stats.malformed >= stats.packets { break }
            Thread.sleep(forTimeInterval: 0.01)
            settled += 10
        }

        let stats = receiver.stats()
        #expect(stats.packets == 5_000)
        #expect(stats.decoded + stats.dropped + stats.malformed == 5_000,
                "mọi packet phải rơi vào đúng một nhóm: \(stats)")
    }
}

// MARK: - §6 OSC Learn

@Suite("AI2 learn hardening")
struct AI2LearnHardeningTests {

    @Test("Learn mặc định TẮT: observe không ghi nhận gì")
    func disabledByDefault() {
        let learn = OSCLearn()
        let recorded = learn.observe(address: "/composition/layers/1/clips/1/connect", args: [.int(1)], timestampNanos: 1)
        #expect(recorded == false)
        #expect(learn.lastObservation() == nil)
    }

    @Test("Telemetry không bao giờ được học dù Learn đang bật")
    func telemetryNeverLearned() {
        let learn = OSCLearn()
        learn.setEnabled(true)
        let telemetry = [
            "/composition/layers/1/clips/1/position",
            "/composition/layers/1/clips/1/values",
            "/composition/layers/1/clips/1/speed",
            "/composition/master/masterfader",
            "/composition/tempocontroller/tempo"
        ]
        for address in telemetry {
            let recorded = learn.observe(address: address, args: [.float(0.5)], timestampNanos: 1)
            #expect(recorded == false, "Telemetry không được học: \(address)")
        }
        #expect(learn.lastObservation() == nil)
    }

    @Test("Address học được lưu đúng args gốc, không parse lại")
    func learnableStoresArgs() {
        let learn = OSCLearn()
        learn.setEnabled(true)
        let args: [OSCArg] = [.int(1), .string("extra")]
        let recorded = learn.observe(
            address: "/composition/layers/3/clips/7/connect",
            args: args,
            timestampNanos: 123_456
        )
        #expect(recorded == true)
        let observed = learn.lastObservation()
        #expect(observed?.address == "/composition/layers/3/clips/7/connect")
        #expect(observed?.args == args)
        #expect(observed?.timestampNanos == 123_456)
    }

    @Test("Tắt Learn giữa chừng: observation cũ được giữ, observation mới bị bỏ")
    func disableStopsObserving() {
        let learn = OSCLearn()
        learn.setEnabled(true)
        _ = learn.observe(address: "/a/connect", args: [.int(1)], timestampNanos: 1)
        learn.setEnabled(false)
        let ignored = learn.observe(address: "/b/connect", args: [.int(2)], timestampNanos: 2)
        #expect(ignored == false)
        #expect(learn.lastObservation()?.address == "/a/connect")
    }

    @Test("clear() xoá observation đang giữ")
    func clearObservation() {
        let learn = OSCLearn()
        learn.setEnabled(true)
        _ = learn.observe(address: "/a/connect", args: [], timestampNanos: 1)
        learn.clear()
        #expect(learn.lastObservation() == nil)
    }
}

// MARK: - §10 + §11 Persistence

@Suite("AI2 store hardening")
struct AI2StoreHardeningTests {

    @Test("Round-trip đầy đủ: 2 Bài + Library + targets + colors + mọi kiểu args + thứ tự")
    func fullRoundTripEquality() throws {
        let store = ProjectStore()

        var project = Project.empty()
        project.settings.listenPort = 7123
        project.settings.targets = [
            OSCTarget(name: "Resolume", host: "127.0.0.1", port: 7001, isEnabled: true, verified: true),
            OSCTarget(name: "Backup", host: "192.168.1.50", port: 8000, isEnabled: false, verified: false)
        ]

        // addedAt phải là mốc tròn giây: ISO8601 không encode fractional seconds,
        // Date() lẻ millisecond sẽ mất phần nhỏ khi round-trip.
        var librarySong = Song(name: "Nhạc nền")
        librarySong.addedAt = Date(timeIntervalSince1970: 1_700_000_000)
        project.library = [librarySong]

        var songA = Folder(name: "Bài A")
        songA.color = "ff8a00"
        let cueA = CueDefinition(name: "GO 1", address: "/composition/layers/1/clips/1/connect", args: [
            .int(-7), .float(1.5), .string("việt"), .blob(Data([1, 2, 3])), .bool(true), .null
        ])
        let cueA2 = CueDefinition(name: "GO 2", address: "/composition/columns/2/connect", args: [.float(0.25)])
        songA.cues = [cueA, cueA2]
        songA.placements = [
            CuePlacement(cueID: cueA.id, frame: 10, durationFrames: 0, laneName: "R1"),
            CuePlacement(cueID: cueA2.id, frame: 999, durationFrames: 45, laneName: "R2")
        ]
        let audioLane = songA.lanes.first { $0.kind == .audio }?.id ?? songA.lanes.first?.id
        songA.audioClips = [AudioClip(
            songID: librarySong.id,
            laneID: try #require(audioLane),
            type: .music,
            timelineStart: 2.5,
            sourceStart: 0,
            sourceEnd: 10,
            volume: 0.8,
            fadeIn: 0.5,
            fadeOut: 1.0
        )]

        var songB = Folder(name: "Bài B")
        songB.color = "2ee06f"
        songB.isHidden = true
        let cueB = CueDefinition(name: "B cue", address: "/x/connect", args: [.int(9)])
        songB.cues = [cueB]
        songB.placements = [CuePlacement(cueID: cueB.id, frame: 5, laneName: "R1")]

        // Migration tự điền recLaneID khi nil (chuẩn hoá có chủ ý) — set sẵn để
        // test này đoán đúng tính identity thuần của encode/decode.
        songA.recLaneID = songA.lanes.first { $0.kind == .record }?.id
        songB.recLaneID = songB.lanes.first { $0.kind == .record }?.id

        project.songs = [songA, songB]
        project.activeSongID = songA.id

        let data = try store.encode(project)
        let decoded = try store.decode(data)
        // Project: Equatable — một assertion phủ UUID, args, targets, colors, ordering.
        #expect(decoded == project)
    }

    @Test("Sửa Bài B sau khi copy từ A không đổi A (value semantics, instance riêng)")
    func crossSongCopyIndependence() {
        var songA = Folder(name: "A")
        let cue = CueDefinition(name: "C", address: "/a/connect")
        songA.cues = [cue]
        songA.placements = [CuePlacement(cueID: cue.id, frame: 1, laneName: "R1")]

        // Copy thủ công giống duplicateFolder: UUID mới cho mọi thứ.
        var songB = Folder(name: "B")
        songB.id = UUID()
        let cueMap = Dictionary(uniqueKeysWithValues: songA.cues.map { ($0.id, UUID()) })
        songB.cues = songA.cues.map { var c = $0; c.id = cueMap[$0.id] ?? UUID(); return c }
        songB.placements = songA.placements.compactMap { p in
            guard let newID = cueMap[p.cueID] else { return nil }
            var np = p
            np.id = UUID()
            np.cueID = newID
            return np
        }

        // Sửa B: A phải nguyên vẹn.
        songB.placements[0].frame = 1234
        songB.cues[0].address = "/changed"
        #expect(songA.placements[0].frame == 1)
        #expect(songA.cues[0].address == "/a/connect")
        #expect(songA.placements[0].id != songB.placements[0].id)
        #expect(songA.cues[0].id != songB.cues[0].id)
    }
}

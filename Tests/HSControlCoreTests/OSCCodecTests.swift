import Testing
import Foundation
@testable import HSControlCore

@Suite("OSC Encoder/Decoder")
struct OSCCodecTests {

    @Test("Round-trip int")
    func roundTripInt() throws {
        let message = OSCMessage(address: "/test", args: [.int(42)])
        let data = try OSCEncoder.encode(message)
        #expect(data.count % 4 == 0)
        guard case .message(let decoded) = try OSCDecoder.decode(data) else {
            Issue.record("Phải decode thành message")
            return
        }
        #expect(decoded == message)
    }

    @Test("Round-trip tất cả kiểu")
    func roundTripAllTypes() throws {
        let message = OSCMessage(address: "/composition/layers/1/clips/2/connect", args: [
            .int(-7), .float(1.5), .string("hello"), .blob(Data([1, 2, 3, 4, 5])), .bool(true), .bool(false), .null
        ])
        let data = try OSCEncoder.encode(message)
        guard case .message(let decoded) = try OSCDecoder.decode(data) else {
            Issue.record("Phải decode thành message")
            return
        }
        #expect(decoded.address == message.address)
        #expect(decoded.args.count == message.args.count)
        #expect(decoded.args == message.args)
    }

    @Test("String padding đúng chuẩn 4 byte")
    func stringPadding() throws {
        // "/a" = 2 byte + null = 3 -> pad 1
        let data = try OSCEncoder.encode(OSCMessage(address: "/a", args: []))
        #expect(data.count % 4 == 0)
        guard case .message(let decoded) = try OSCDecoder.decode(data) else {
            Issue.record("decode lỗi")
            return
        }
        #expect(decoded.address == "/a")
    }

    @Test("Bundle + message con")
    func bundleRoundTrip() throws {
        let bundle = OSCBundle(
            timeTag: 1,
            messages: [OSCMessage(address: "/one", args: [.int(1)])],
            bundles: [OSCBundle(messages: [OSCMessage(address: "/two", args: [.string("x")])])]
        )
        let data = try OSCEncoder.encode(bundle)
        guard case .bundle(let decoded) = try OSCDecoder.decode(data) else {
            Issue.record("Phải decode thành bundle")
            return
        }
        let flat = decoded.flattened()
        #expect(flat.count == 2)
        #expect(flat[0].address == "/one")
        #expect(flat[1].address == "/two")
    }

    @Test("Bundle lồng quá 16 cấp bị từ chối")
    func bundleDepthLimit() throws {
        var bundle = OSCBundle(messages: [OSCMessage(address: "/deep", args: [])])
        for _ in 0..<20 {
            bundle = OSCBundle(bundles: [bundle])
        }
        #expect(throws: OSCError.self) {
            _ = try OSCEncoder.encode(bundle)
        }
    }

    @Test("Packet hỏng không crash")
    func malformedPackets() {
        let cases: [Data] = [
            Data(),
            Data([0x00]),
            Data([0x2f]),                                   // "/" nhưng hết
            Data([0x2f, 0x61, 0x00]),                       // thiếu padding
            Data("#bundle".utf8),                           // thiếu size
            Data(repeating: 0xFF, count: 64)
        ]
        for data in cases {
            #expect(throws: OSCError.self) {
                _ = try OSCDecoder.decode(data)
            }
        }
    }

    @Test("Address không dẫn đầu bằng / bị từ chối khi encode")
    func invalidAddress() {
        #expect(throws: OSCError.self) {
            _ = try OSCEncoder.encode(OSCMessage(address: "no-slash", args: []))
        }
    }

    @Test("Float giữ đúng bit pattern")
    func floatBits() throws {
        let message = OSCMessage(address: "/f", args: [.float(0.1)])
        let data = try OSCEncoder.encode(message)
        guard case .message(let decoded) = try OSCDecoder.decode(data) else {
            Issue.record("decode lỗi")
            return
        }
        #expect(decoded.args.first == .float(0.1))
    }
}

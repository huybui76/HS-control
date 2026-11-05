import Foundation

/// Decoder OSC tự viết. Chịu được packet hỏng mà không crash.
public enum OSCDecoder {

    public enum Decoded: Equatable, Sendable {
        case message(OSCMessage)
        case bundle(OSCBundle)
    }

    public static func decode(_ data: Data) throws -> Decoded {
        try decode(data, depth: 0)
    }

    public static func decodeMessage(_ data: Data) throws -> OSCMessage? {
        if let message = try? decode(data) {
            switch message {
            case .message(let value): return value
            case .bundle(let bundle): return bundle.flattened().first
            }
        }
        return nil
    }

    private static func decode(_ data: Data, depth: Int) throws -> Decoded {
        guard depth <= 16 else { throw OSCError.bundleDepthExceeded }
        guard !data.isEmpty else { throw OSCError.malformedPacket }

        if data.starts(with: Data("#bundle".utf8)) {
            return .bundle(try decodeBundle(data, depth: depth))
        }
        return .message(try decodeMessagePayload(data))
    }

    private static func decodeBundle(_ data: Data, depth: Int) throws -> OSCBundle {
        var reader = Reader(data: data)
        guard let tag = try reader.readString(), tag == "#bundle" else { throw OSCError.malformedPacket }
        guard let timeTag = reader.readUInt64() else { throw OSCError.truncated }

        var bundle = OSCBundle(timeTag: timeTag)
        while let size = reader.readUInt32() {
            guard let payload = reader.readData(count: Int(size)) else { throw OSCError.truncated }
            let decoded = try decode(payload, depth: depth + 1)
            switch decoded {
            case .message(let message): bundle.messages.append(message)
            case .bundle(let child): bundle.bundles.append(child)
            }
        }
        return bundle
    }

    private static func decodeMessagePayload(_ data: Data) throws -> OSCMessage {
        var reader = Reader(data: data)
        guard let address = try reader.readString(), !address.isEmpty else { throw OSCError.emptyAddress }
        guard let tagString = try reader.readString(), tagString.hasPrefix(",") else { throw OSCError.malformedPacket }

        var args: [OSCArg] = []
        for tag in tagString.dropFirst() {
            switch tag {
            case "i":
                guard let value = reader.readInt32() else { throw OSCError.truncated }
                args.append(.int(value))
            case "f":
                guard let value = reader.readFloat32() else { throw OSCError.truncated }
                args.append(.float(value))
            case "s":
                guard let value = try reader.readString() else { throw OSCError.truncated }
                args.append(.string(value))
            case "b":
                guard let size = reader.readUInt32(), let blob = reader.readData(count: Int(size)) else {
                    throw OSCError.truncated
                }
                args.append(.blob(blob))
            case "T":
                args.append(.bool(true))
            case "F":
                args.append(.bool(false))
            case "N":
                args.append(.null)
            default:
                throw OSCError.unsupportedTypeTag(tag)
            }
        }
        return OSCMessage(address: address, args: args)
    }

    /// Đọc tuần tự, mọi thao tác đều có kiểm tra biên.
    private struct Reader {
        let data: Data
        var offset: Int = 0

        init(data: Data) { self.data = data }

        mutating func readUInt32() -> UInt32? {
            guard offset + 4 <= data.count else { return nil }
            let value = data.withUnsafeBytes { buffer -> UInt32 in
                buffer.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
            }
            offset += 4
            return UInt32(bigEndian: value)
        }

        mutating func readUInt64() -> UInt64? {
            guard offset + 8 <= data.count else { return nil }
            let value = data.withUnsafeBytes { buffer -> UInt64 in
                buffer.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
            }
            offset += 8
            return UInt64(bigEndian: value)
        }

        mutating func readInt32() -> Int32? {
            guard let raw = readRawUInt32() else { return nil }
            return Int32(bitPattern: raw)
        }

        mutating func readFloat32() -> Float? {
            guard let raw = readRawUInt32() else { return nil }
            return Float(bitPattern: raw)
        }

        mutating func readRawUInt32() -> UInt32? {
            guard offset + 4 <= data.count else { return nil }
            let value = data.withUnsafeBytes { buffer -> UInt32 in
                buffer.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
            }
            offset += 4
            return UInt32(bigEndian: value)
        }

        mutating func readString() throws -> String? {
            guard offset < data.count else { return nil }
            var end = offset
            while end < data.count, data[end] != 0 { end += 1 }
            guard end < data.count else { throw OSCError.truncated }
            let bytes = data[offset..<end]
            // Bỏ padding 4 byte.
            let consumed = (end - offset) + 1
            let padded = ((consumed + 3) / 4) * 4
            offset += padded
            guard offset <= data.count else { throw OSCError.truncated }
            return String(decoding: bytes, as: UTF8.self)
        }

        mutating func readData(count: Int) -> Data? {
            guard count >= 0, offset + count <= data.count else { return nil }
            let slice = data[offset..<(offset + count)]
            offset += count
            // blob cũng padding 4 byte
            let remainder = offset % 4
            if remainder != 0 { offset += 4 - remainder }
            guard offset <= data.count else { return nil }
            return Data(slice)
        }
    }
}

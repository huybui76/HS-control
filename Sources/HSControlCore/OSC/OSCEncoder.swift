import Foundation

/// Một OSC message đã decode. Chỉ tạo khi thực sự cần (xem OSCReceiver).
public struct OSCMessage: Equatable, Sendable {
    public var address: String
    public var args: [OSCArg]

    public init(address: String, args: [OSCArg] = []) {
        self.address = address
        self.args = args
    }
}

/// OSC bundle. Depth tối đa 16 theo spec.
public struct OSCBundle: Equatable, Sendable {
    public var timeTag: UInt64
    public var messages: [OSCMessage]
    public var bundles: [OSCBundle]

    public init(timeTag: UInt64 = 1, messages: [OSCMessage] = [], bundles: [OSCBundle] = []) {
        self.timeTag = timeTag
        self.messages = messages
        self.bundles = bundles
    }

    /// Toàn bộ message theo thứ tự phát.
    public func flattened() -> [OSCMessage] {
        var result: [OSCMessage] = []
        for message in messages { result.append(message) }
        for bundle in bundles { result.append(contentsOf: bundle.flattened()) }
        return result
    }
}

public enum OSCError: Error, Equatable, Sendable {
    case malformedPacket
    case truncated
    case addressMissingLeadingSlash
    case unsupportedTypeTag(Character)
    case bundleDepthExceeded
    case emptyAddress
}

/// Encoder OSC tự viết — không dùng thư viện ngoài.
/// Big endian, padding 4 byte cho string/blob.
public enum OSCEncoder {

    public static func encode(_ message: OSCMessage) throws -> Data {
        guard !message.address.isEmpty else { throw OSCError.emptyAddress }
        guard message.address.hasPrefix("/") else { throw OSCError.addressMissingLeadingSlash }

        var out = Data()
        appendString(message.address, to: &out)
        appendString(typeTags(message.args), to: &out)
        for arg in message.args {
            appendArg(arg, to: &out)
        }
        return out
    }

    public static func encode(_ bundle: OSCBundle) throws -> Data {
        try encode(bundle, depth: 0)
    }

    private static func encode(_ bundle: OSCBundle, depth: Int) throws -> Data {
        guard depth <= 16 else { throw OSCError.bundleDepthExceeded }
        // "#bundle\0" phải đúng 8 byte để timetag nằm ở offset 8.
        var out = Data("#bundle".utf8)
        out.append(0)
        var timeTag = bundle.timeTag.bigEndian
        withUnsafeBytes(of: &timeTag) { out.append(contentsOf: $0) }
        for message in bundle.messages {
            let payload = try encode(message)
            var size = UInt32(payload.count).bigEndian
            withUnsafeBytes(of: &size) { out.append(contentsOf: $0) }
            out.append(payload)
        }
        for child in bundle.bundles {
            let payload = try encode(child, depth: depth + 1)
            var size = UInt32(payload.count).bigEndian
            withUnsafeBytes(of: &size) { out.append(contentsOf: $0) }
            out.append(payload)
        }
        return out
    }

    private static func typeTags(_ args: [OSCArg]) -> String {
        var tags = ","
        for arg in args {
            switch arg {
            case .int: tags.append("i")
            case .float: tags.append("f")
            case .string: tags.append("s")
            case .blob: tags.append("b")
            case .bool(true): tags.append("T")
            case .bool(false): tags.append("F")
            case .null: tags.append("N")
            }
        }
        return tags
    }

    private static func appendString(_ string: String, to data: inout Data) {
        var bytes = Data(string.utf8)
        bytes.append(0)
        data.append(bytes)
        let remainder = data.count % 4
        if remainder != 0 { data.append(contentsOf: [UInt8](repeating: 0, count: 4 - remainder)) }
    }

    private static func appendArg(_ arg: OSCArg, to data: inout Data) {
        switch arg {
        case .int(let value):
            var be = value.bigEndian
            withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
        case .float(let value):
            var bits = value.bitPattern.bigEndian
            withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
        case .string(let value):
            appendString(value, to: &data)
        case .blob(let blob):
            var size = UInt32(blob.count).bigEndian
            withUnsafeBytes(of: &size) { data.append(contentsOf: $0) }
            data.append(blob)
            let remainder = data.count % 4
            if remainder != 0 { data.append(contentsOf: [UInt8](repeating: 0, count: 4 - remainder)) }
        case .bool, .null:
            break
        }
    }
}

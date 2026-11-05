import Foundation

/// Giá trị OSC. Giữ đúng tập kiểu mà HS TIMECODE cũ ghi được, không mở rộng thêm.
public enum OSCArg: Codable, Equatable, Sendable {
    case int(Int32)
    case float(Float)
    case string(String)
    case blob(Data)
    case bool(Bool)
    case null

    private enum CodingKeys: String, CodingKey { case type, value }

    private enum Kind: String, Codable {
        case int, float, string, blob, bool, null
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .type) {
        case .int:
            self = .int(try container.decode(Int32.self, forKey: .value))
        case .float:
            self = .float(try container.decode(Float.self, forKey: .value))
        case .string:
            self = .string(try container.decode(String.self, forKey: .value))
        case .blob:
            self = .blob(try container.decode(Data.self, forKey: .value))
        case .bool:
            self = .bool(try container.decode(Bool.self, forKey: .value))
        case .null:
            self = .null
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .int(let value):
            try container.encode(Kind.int, forKey: .type)
            try container.encode(value, forKey: .value)
        case .float(let value):
            try container.encode(Kind.float, forKey: .type)
            try container.encode(value, forKey: .value)
        case .string(let value):
            try container.encode(Kind.string, forKey: .type)
            try container.encode(value, forKey: .value)
        case .blob(let value):
            try container.encode(Kind.blob, forKey: .type)
            try container.encode(value, forKey: .value)
        case .bool(let value):
            try container.encode(Kind.bool, forKey: .type)
            try container.encode(value, forKey: .value)
        case .null:
            try container.encode(Kind.null, forKey: .type)
        }
    }

    /// Chuỗi hiển thị trên monitor và inspector.
    public var displayText: String {
        switch self {
        case .int(let value): return String(value)
        case .float(let value): return String(format: "%g", value)
        case .string(let value): return value
        case .blob(let value): return "blob(\(value.count)B)"
        case .bool(let value): return value ? "true" : "false"
        case .null: return "nil"
        }
    }
}

public extension Array where Element == OSCArg {
    var displayText: String { map(\.displayText).joined(separator: " ") }
}

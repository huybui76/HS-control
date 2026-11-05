import Foundation

/// Một target OSC. Mỗi target gửi/nhận độc lập — target lỗi không ảnh hưởng target khác.
public struct OSCTarget: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var host: String
    public var port: UInt16
    public var isEnabled: Bool
    /// Chỉ true sau khi nhận được phản hồi verify thật (xem OSCVerify, M2).
    public var verified: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        host: String,
        port: UInt16,
        isEnabled: Bool = true,
        verified: Bool = false
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.isEnabled = isEnabled
        self.verified = verified
    }
}

/// Bộ lọc khi ghi OSC — giống các preset của bản Electron.
public enum RecFilterPreset: String, Codable, CaseIterable, Sendable {
    /// Chỉ /connect (khuyên dùng).
    case connect
    /// /connect + /columns/.../connect
    case connectColumns
    /// Bỏ mọi phản hồi tần suất cao.
    case all
    /// Regex tuỳ chỉnh.
    case regex
}

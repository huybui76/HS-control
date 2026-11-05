import Foundation

/// Một file audio trong Library (dùng chung cho nhiều Bài).
///
/// KHÔNG lưu absolute path làm dữ liệu chính: `bookmark` là security-scoped bookmark.
/// `relativeHint` chỉ để hiển thị/khôi phục khi bookmark hỏng.
public struct Song: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var bookmark: Data
    public var relativeHint: String
    public var duration: Double
    public var sampleRate: Double
    public var channelCount: Int
    public var fileSize: Int64
    public var addedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        bookmark: Data = Data(),
        relativeHint: String = "",
        duration: Double = 0,
        sampleRate: Double = 0,
        channelCount: Int = 0,
        fileSize: Int64 = 0,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.bookmark = bookmark
        self.relativeHint = relativeHint
        self.duration = duration
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.fileSize = fileSize
        self.addedAt = addedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? "Audio"
        bookmark = (try? c.decode(Data.self, forKey: .bookmark)) ?? Data()
        relativeHint = (try? c.decode(String.self, forKey: .relativeHint)) ?? ""
        duration = (try? c.decode(Double.self, forKey: .duration)) ?? 0
        sampleRate = (try? c.decode(Double.self, forKey: .sampleRate)) ?? 0
        channelCount = (try? c.decode(Int.self, forKey: .channelCount)) ?? 0
        fileSize = (try? c.decode(Int64.self, forKey: .fileSize)) ?? 0
        addedAt = (try? c.decode(Date.self, forKey: .addedAt)) ?? Date()
    }
}

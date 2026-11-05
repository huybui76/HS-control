import Foundation

/// Root object của file `.hsc`. Codable + versioned.
public struct Project: Codable, Equatable, Sendable {
    /// Schema version hiện tại. Tăng khi cấu trúc thay đổi không tương thích.
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var settings: Settings
    public var library: [Song]
    public var songs: [Folder]
    public var activeSongID: UUID?

    public init(
        schemaVersion: Int = Project.currentSchemaVersion,
        settings: Settings = Settings(),
        library: [Song] = [],
        songs: [Folder] = [],
        activeSongID: UUID? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.settings = settings
        self.library = library
        self.songs = songs
        self.activeSongID = activeSongID
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = (try? c.decode(Int.self, forKey: .schemaVersion)) ?? 1
        settings = (try? c.decode(Settings.self, forKey: .settings)) ?? Settings()
        library = (try? c.decode([Song].self, forKey: .library)) ?? []
        songs = (try? c.decode([Folder].self, forKey: .songs)) ?? []
        activeSongID = try? c.decodeIfPresent(UUID.self, forKey: .activeSongID)
        if activeSongID == nil { activeSongID = songs.first?.id }
    }

    /// Project trống hợp lệ để mở app lần đầu.
    public static func empty() -> Project {
        let folder = Folder(name: "Bài 1")
        return Project(songs: [folder], activeSongID: folder.id)
    }

    // MARK: - Truy vấn

    public func folder(withID id: UUID?) -> Folder? {
        guard let id else { return nil }
        return songs.first { $0.id == id }
    }

    public var activeFolder: Folder? {
        folder(withID: activeSongID)
    }

    public func song(withID id: UUID) -> Song? {
        library.first { $0.id == id }
    }

    public mutating func updateFolder(_ folder: Folder) {
        guard let index = songs.firstIndex(where: { $0.id == folder.id }) else { return }
        songs[index] = folder
    }

    /// Xoá Bài KHÔNG xoá file trong Library.
    public mutating func removeFolder(id: UUID) {
        songs.removeAll { $0.id == id }
        if activeSongID == id { activeSongID = songs.first?.id }
    }
}

import Foundation

/// Đọc/ghi `.hsc` với save ATOMIC.
///
/// Không bao giờ ghi trực tiếp lên file đích: ghi temp -> fsync -> replaceItemAt.
/// Crash giữa chừng để lại file cũ nguyên vẹn.
public struct ProjectStore: Sendable {

    public enum StoreError: Error, Sendable {
        case encodeFailed(String)
        case decodeFailed(String)
        case replaceFailed(String)
    }

    private let decoder: JSONDecoder

    public init() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    // MARK: - Encode / decode

    public func encode(_ project: Project) throws -> Data {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            return try encoder.encode(project)
        } catch {
            throw StoreError.encodeFailed("\(error)")
        }
    }

    public func decode(_ data: Data) throws -> Project {
        let project: Project
        do {
            project = try decoder.decode(Project.self, from: data)
        } catch {
            throw StoreError.decodeFailed("\(error)")
        }
        return try SchemaMigration.migrate(project)
    }

    // MARK: - Save

    public func save(_ project: Project, to url: URL) throws {
        let data = try encode(project)
        try writeAtomically(data, to: url)
    }

    /// Ghi atomic. Dùng cho cả autosave.
    public func writeAtomically(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let temporaryURL = directory.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        do {
            try data.write(to: temporaryURL, options: [.atomic])
        } catch {
            throw StoreError.replaceFailed("write temp: \(error)")
        }

        // fsync để dữ liệu thực sự xuống đĩa trước khi thay thế.
        if let handle = try? FileHandle(forWritingTo: temporaryURL) {
            try? handle.synchronize()
            try? handle.close()
        }

        do {
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temporaryURL)
            } else {
                try FileManager.default.moveItem(at: temporaryURL, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw StoreError.replaceFailed("replace: \(error)")
        }

        // Xoá temp còn sót nếu replaceItemAt đã tiêu thụ nó.
        try? FileManager.default.removeItem(at: temporaryURL)
    }

    public func load(from url: URL) throws -> Project {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw StoreError.decodeFailed("read: \(error)")
        }
        return try Self.migrateIfNeeded(data: data, decoder: decoder)
    }

    /// Migration hook. V1 chỉ có schema 1 nhưng vẫn đi qua đây để sau này thêm bước.
    public static func migrateIfNeeded(data: Data, decoder: JSONDecoder) throws -> Project {
        let project = try decoder.decode(Project.self, from: data)
        return try SchemaMigration.migrate(project)
    }
}

// MARK: - Đường dẫn chuẩn

public enum AppPaths {
    public static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("com.hs.control", isDirectory: true)
    }

    public static var autosaveURL: URL {
        supportDirectory.appendingPathComponent("autosave.hsc")
    }

    public static var peakCacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches")
        return base.appendingPathComponent("com.hs.control/peaks", isDirectory: true)
    }

    public static func ensureDirectories() {
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: peakCacheDirectory, withIntermediateDirectories: true)
    }
}

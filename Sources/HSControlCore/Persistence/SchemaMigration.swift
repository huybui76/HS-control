import Foundation

/// Migration project. Không cần import JSON v12 của bản Electron.
/// Chỉ nâng schema nội bộ giữa các phiên bản .hsc.
public enum SchemaMigration {

    public enum MigrationError: Error, Sendable {
        case unsupportedSchema(Int)
    }

    public static func migrate(_ project: Project) throws -> Project {
        var result = project
        // schemaVersion 0 hoặc thiếu -> coi như 1 (bản đầu tiên).
        if result.schemaVersion <= 0 { result.schemaVersion = 1 }
        guard result.schemaVersion <= Project.currentSchemaVersion else {
            throw MigrationError.unsupportedSchema(result.schemaVersion)
        }

        if result.activeSongID == nil { result.activeSongID = result.songs.first?.id }

        // Chuẩn hoá từng Bài: đảm bảo recLaneID trỏ tới lane hợp lệ.
        for index in result.songs.indices {
            var folder = result.songs[index]
            if let recLane = folder.recLaneID, folder.lane(withID: recLane) == nil {
                folder.recLaneID = folder.lanes.first { $0.kind == .record }?.id
            }
            if folder.recLaneID == nil {
                folder.recLaneID = folder.lanes.first { $0.kind == .record }?.id
            }
            // Placement mồ côi (cue đã bị xoá) bị bỏ — không để scheduler gặp nil.
            let cueIDs = Set(folder.cues.map(\.id))
            folder.placements.removeAll { !cueIDs.contains($0.cueID) }
            result.songs[index] = folder
        }

        return result
    }
}

import Foundation

/// Cache dữ liệu Bài đã làm phẳng cho vòng lặp 10 ms.
///
/// Vì sao cần: `flattenedCues()` sắp xếp và tạo dictionary mỗi lần gọi. Ở 100 tick/giây
/// với 5000 cue, việc đó đốt CPU vô ích và tạo áp lực GC. Cache chỉ dựng lại khi
/// project/folder thật sự thay đổi (revision tăng).
struct FolderSnapshot: Sendable {
    var folderID: UUID
    var revision: UInt64
    var fps: FPS
    var cues: [FlatCue]
    var audioClips: [AudioClip]
    var audioClipsByID: [UUID: AudioClip]
    var contentEndSeconds: Double

    static func make(folder: Folder, fps: FPS, revision: UInt64) -> FolderSnapshot {
        let cues = folder.flattenedCues()
        var map: [UUID: AudioClip] = [:]
        map.reserveCapacity(folder.audioClips.count)
        for clip in folder.audioClips { map[clip.id] = clip }
        return FolderSnapshot(
            folderID: folder.id,
            revision: revision,
            fps: fps,
            cues: cues,
            audioClips: folder.audioClips,
            audioClipsByID: map,
            contentEndSeconds: folder.contentEndSeconds(fps: fps)
        )
    }
}

extension PlaybackEngine {

    /// Bump revision để cache dựng lại. Gọi mỗi khi project thay đổi nội dung.
    func invalidateFolderCache() {
        stateLock.withLock { $0.revision &+= 1 }
    }

    /// Snapshot Bài đang active, dựng lại chỉ khi revision/fps/folder đổi.
    func currentFolderSnapshot() -> FolderSnapshot? {
        let (folder, fps, revision, cached) = stateLock.withLock {
            ($0.project.activeFolder, $0.project.settings.fps, $0.revision, $0.cached)
        }
        guard let folder else { return nil }
        if let cached, cached.revision == revision, cached.fps == fps, cached.folderID == folder.id {
            return cached
        }
        let rebuilt = FolderSnapshot.make(folder: folder, fps: fps, revision: revision)
        stateLock.withLock { $0.cached = rebuilt }
        return rebuilt
    }
}

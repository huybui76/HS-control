import Testing
import Foundation
@testable import HSControlCore

/// Kiểm tra cache snapshot không trả dữ liệu cũ sau khi sửa Bài.
@Suite("Folder snapshot cache", .serialized)
struct FolderSnapshotTests {

    @Test("Snapshot dựng lại khi nội dung Bài đổi")
    func invalidatesOnChange() throws {
        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { _ in })

        var folder = Folder(name: "Bài")
        let definition = CueDefinition(name: "A", address: "/a")
        folder.cues = [definition]
        folder.placements = [CuePlacement(cueID: definition.id, frame: 10, laneName: "R1")]
        var project = Project(songs: [folder], activeSongID: folder.id)
        project.settings.fps = .fps30
        engine.setProject(project)

        let first = try #require(engine.currentFolderSnapshot())
        #expect(first.cues.count == 1)

        // Thêm cue mới.
        var updated = folder
        let second = CueDefinition(name: "B", address: "/b")
        updated.cues.append(second)
        updated.placements.append(CuePlacement(cueID: second.id, frame: 20, laneName: "R1"))
        engine.updateActiveFolder(updated)

        let refreshed = try #require(engine.currentFolderSnapshot())
        #expect(refreshed.cues.count == 2)
        #expect(refreshed.cues.map(\.placement.frame) == [10, 20])
    }

    @Test("Snapshot giữ nguyên khi không đổi (không sắp xếp lại)")
    func stableWhenUnchanged() throws {
        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { _ in })
        let folder = Folder(name: "Bài")
        engine.setProject(Project(songs: [folder], activeSongID: folder.id))

        let first = try #require(engine.currentFolderSnapshot())
        let second = try #require(engine.currentFolderSnapshot())
        #expect(first.revision == second.revision)
    }

    @Test("contentEndSeconds tính từ cue và clip xa nhất")
    func contentEnd() throws {
        let lane = Lane(name: "A1", kind: .audio)
        var folder = Folder(name: "Bài", lanes: [lane])
        let clip = AudioClip(
            songID: UUID(), laneID: lane.id, type: .music,
            timelineStart: 90, sourceStart: 0, sourceEnd: 10
        )
        folder.audioClips = [clip]
        let definition = CueDefinition(name: "Late", address: "/late")
        folder.cues = [definition]
        folder.placements = [CuePlacement(cueID: definition.id, frame: 30 * 150, laneName: "R1")]

        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { _ in })
        engine.setProject(Project(songs: [folder], activeSongID: folder.id))

        let snapshot = try #require(engine.currentFolderSnapshot())
        // Cue tại 150s xa hơn clip kết thúc 100s.
        #expect(abs(snapshot.contentEndSeconds - 150) < 0.001)
    }
}

import Testing
import Foundation
@testable import HSControlCore

@Suite("Project persistence")
struct PersistenceTests {

    @Test("Round-trip project")
    func roundTrip() throws {
        let store = ProjectStore()
        var project = Project.empty()
        project.settings.fps = .fps60
        project.settings.listenPort = 7100
        var folder = try #require(project.activeFolder)
        let cue = CueDefinition(name: "Intro", address: "/composition/layers/1/clips/1/connect", args: [.int(1)])
        folder.cues = [cue]
        folder.placements = [CuePlacement(cueID: cue.id, frame: 120, laneName: "R1")]
        project.updateFolder(folder)

        let data = try store.encode(project)
        let decoded = try store.decode(data)
        #expect(decoded.settings.fps == .fps60)
        #expect(decoded.settings.listenPort == 7100)
        #expect(decoded.activeFolder?.placements.count == 1)
        #expect(decoded.activeFolder?.placements.first?.frame == 120)
    }

    @Test("Save ghi file và load lại được")
    func saveLoad() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hscontrol-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appendingPathComponent("show.hsc")
        let store = ProjectStore()
        let project = Project.empty()
        try store.save(project, to: url)
        #expect(FileManager.default.fileExists(atPath: url.path))

        let loaded = try store.load(from: url)
        #expect(loaded.songs.count == 1)
        #expect(loaded.schemaVersion == Project.currentSchemaVersion)
    }

    @Test("Save atomic không phá file cũ khi ghi đè")
    func atomicOverwrite() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hscontrol-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appendingPathComponent("show.hsc")
        let store = ProjectStore()

        var first = Project.empty()
        first.settings.masterVolume = 0.5
        try store.save(first, to: url)
        let originalData = try Data(contentsOf: url)

        var second = Project.empty()
        second.settings.masterVolume = 0.7
        try store.save(second, to: url)

        let loaded = try store.load(from: url)
        #expect(loaded.settings.masterVolume == 0.7)
        #expect(originalData != (try Data(contentsOf: url)))
    }

    @Test("Không để lại file temp sau khi save")
    func noTempLeftovers() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hscontrol-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appendingPathComponent("show.hsc")
        try ProjectStore().save(Project.empty(), to: url)

        let contents = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(contents == ["show.hsc"])
    }

    @Test("Migration bỏ placement mồ côi")
    func migrationDropsOrphans() throws {
        var project = Project.empty()
        var folder = try #require(project.activeFolder)
        folder.placements = [CuePlacement(cueID: UUID(), frame: 10, laneName: "R1")]
        project.updateFolder(folder)

        let store = ProjectStore()
        let data = try store.encode(project)
        let loaded = try store.decode(data)
        #expect(loaded.activeFolder?.placements.isEmpty == true)
    }

    @Test("Migration gán recLane mặc định")
    func migrationAssignsRecLane() throws {
        var project = Project.empty()
        var folder = try #require(project.activeFolder)
        folder.recLaneID = UUID() // lane không tồn tại
        project.updateFolder(folder)

        let store = ProjectStore()
        let loaded = try store.decode(store.encode(project))
        let recLane = loaded.activeFolder?.recLaneID
        #expect(recLane != nil)
        #expect(loaded.activeFolder?.lane(withID: recLane!) != nil)
    }

    @Test("Schema tương lai bị từ chối")
    func futureSchemaRejected() throws {
        var project = Project.empty()
        project.schemaVersion = 99
        let store = ProjectStore()
        let data = try store.encode(project)
        #expect(throws: SchemaMigration.MigrationError.self) {
            _ = try store.decode(data)
        }
    }

    @Test("Xoá Bài không xoá Library")
    func removeFolderKeepsLibrary() throws {
        var project = Project.empty()
        let song = Song(name: "Intro.wav", duration: 60)
        project.library = [song]
        let folderID = try #require(project.activeSongID)

        project.removeFolder(id: folderID)
        #expect(project.songs.isEmpty)
        #expect(project.library.count == 1)
        #expect(project.library.first?.id == song.id)
    }

    @Test("Bài isolation: cue của Bài A không xuất hiện ở Bài B")
    func folderIsolation() throws {
        var project = Project.empty()
        let cue = CueDefinition(name: "A cue", address: "/a")
        var folderA = try #require(project.activeFolder)
        folderA.cues = [cue]
        folderA.placements = [CuePlacement(cueID: cue.id, frame: 90, laneName: "R1")]
        project.updateFolder(folderA)

        let folderB = Folder(name: "Bài 2")
        project.songs.append(folderB)
        project.activeSongID = folderB.id

        #expect(project.activeFolder?.flattenedCues().isEmpty == true)
        #expect(project.folder(withID: folderA.id)?.flattenedCues().count == 1)
    }
}

@Suite("Undo history")
struct UndoHistoryTests {

    @Test("Undo/redo cơ bản")
    func basicUndoRedo() {
        let history = UndoHistory()
        var folder = Folder(name: "B")
        folder.name = "before"
        history.record(folder, label: "Đổi tên")

        folder.name = "after"
        let undone = history.undo(current: folder)
        #expect(undone?.folder.name == "before")
        #expect(history.canRedo)

        // Redo đưa trạng thái tại thời điểm undo trở lại.
        let redone = history.redo(current: undone?.folder ?? folder)
        #expect(redone?.folder.name == "after")
    }

    @Test("Giới hạn 60 bước")
    func limit() {
        let history = UndoHistory(limit: 60)
        for index in 0..<100 {
            history.record(Folder(name: "B\(index)"), label: "s\(index)")
        }
        #expect(history.depth == 60)
    }

    @Test("Thao tác mới xoá redo stack")
    func newActionClearsRedo() {
        let history = UndoHistory()
        let folder = Folder(name: "B")
        history.record(folder, label: "a")
        _ = history.undo(current: Folder(name: "B2"))
        #expect(history.canRedo)
        history.record(Folder(name: "B3"), label: "b")
        #expect(!history.canRedo)
    }
}

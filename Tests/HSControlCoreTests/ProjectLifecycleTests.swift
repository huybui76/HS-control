import Testing
import Foundation
@testable import HSControlCore

/// Vòng đời project thật: tạo -> sửa -> lưu -> mở lại -> so sánh từng trường.
///
/// Mục tiêu M11 §18: không mất UUID, vị trí, args, target, thứ tự Bài, màu, tham chiếu audio.
@Suite("Project lifecycle persistence")
struct ProjectLifecycleTests {

    private func makeRichProject() -> Project {
        var project = Project.empty()

        let music = Song(
            name: "intro.wav", bookmark: Data([1, 2, 3, 4]),
            relativeHint: "audio/intro.wav", duration: 180.5,
            sampleRate: 48_000, channelCount: 2, fileSize: 12_345_678
        )
        let sfx = Song(
            name: "hit.wav", bookmark: Data([9, 8, 7]),
            relativeHint: "audio/hit.wav", duration: 3
        )
        project.library = [music, sfx]

        var folderA = Folder(name: "Bài A", color: "#ff0000")
        let audioLaneID = folderA.lanes.first { $0.kind == .audio }!.id
        let recordLaneID = folderA.lanes.first { $0.kind == .record }!.id
        folderA.recLaneID = recordLaneID

        let cue1 = CueDefinition(
            name: "Intro", address: "/composition/layers/1/clips/1/connect",
            args: [.int(1), .string("hello"), .float(0.75)],
            mode: .trigger, color: "#00ff00", note: "note A"
        )
        let cue2 = CueDefinition(
            name: "Hold", address: "/composition/layers/2/clips/3/connect",
            args: [.int(1)], mode: .piano, releaseArgs: [.int(0)]
        )
        folderA.cues = [cue1, cue2]
        folderA.placements = [
            CuePlacement(cueID: cue1.id, frame: 30, laneName: "R1"),
            CuePlacement(cueID: cue2.id, frame: 300, durationFrames: 90, laneName: "R2", isEnabled: false)
        ]
        folderA.audioClips = [
            AudioClip(songID: music.id, laneID: audioLaneID, type: .music,
                      timelineStart: 0, sourceStart: 0, sourceEnd: 180.5,
                      volume: 0.8, fadeIn: 1.5, fadeOut: 2.5),
            AudioClip(songID: sfx.id, laneID: audioLaneID, type: .sfx,
                      timelineStart: 42.25, sourceStart: 0.5, sourceEnd: 2.5, isMuted: true)
        ]
        folderA.playbackState = PlaybackState(
            playheadFrame: 1234, isPlaying: false, speed: 1.5,
            viewStartSeconds: 12.5, pixelsPerSecond: 40, verticalScroll: 3
        )

        var folderB = Folder(name: "Bài B", color: "#0000ff")
        let cue3 = CueDefinition(name: "Outro", address: "/composition/columns/9/connect")
        folderB.cues = [cue3]
        folderB.placements = [CuePlacement(cueID: cue3.id, frame: 600, laneName: "R1")]

        project.songs = [folderA, folderB]
        project.activeSongID = folderB.id

        var settings = Settings()
        settings.fps = .fps25
        settings.listenPort = 7123
        settings.masterVolume = 0.65
        settings.midiTemplate = "/midi/ch{c}/note/{n}"
        settings.playbackEndMode = .contentEndPlus10
        settings.loop = true
        settings.smpteInput = true
        settings.recFilter = .connectColumns
        settings.recFilterRegex = "^/custom/"
        settings.targets = [
            OSCTarget(name: "Resolume", host: "192.168.1.10", port: 7001, isEnabled: true),
            OSCTarget(name: "Backup", host: "192.168.1.11", port: 7002, isEnabled: false, verified: true)
        ]
        project.settings = settings

        return project
    }

    @Test("Save -> load giữ nguyên mọi trường")
    func fullRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("hscontrol-lifecycle-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("show.hsc")

        let store = ProjectStore()
        // `SchemaMigration` chuẩn hoá `recLaneID` cho Bài chưa có (hành vi có chủ đích,
        // đã có test riêng). Vì vậy so sánh trên bản ĐÃ đi qua migration một lần:
        // đây mới là ngữ nghĩa "save rồi load lại đúng như đang có trên đĩa".
        let original = try store.decode(try store.encode(makeRichProject()))
        try store.save(original, to: url)
        let loaded = try store.load(from: url)

        // So sánh toàn bộ — Equatable loại trừ mọi sai lệch ngầm.
        #expect(loaded == original, "Project sau load khác bản gốc")

        // Kiểm tra chi tiết từng nhóm để báo lỗi dễ đọc nếu có regression.
        #expect(loaded.library.map(\.id) == original.library.map(\.id))
        #expect(loaded.library.map(\.name) == original.library.map(\.name))
        #expect(loaded.songs.map(\.id) == original.songs.map(\.id))
        #expect(loaded.songs.map(\.name) == original.songs.map(\.name))
        #expect(loaded.songs.map(\.color) == original.songs.map(\.color))
        #expect(loaded.activeSongID == original.activeSongID)
        #expect(loaded.settings == original.settings)

        let loadedA = try #require(loaded.songs.first)
        let originalA = try #require(original.songs.first)
        #expect(loadedA.cues == originalA.cues)
        #expect(loadedA.placements == originalA.placements)
        #expect(loadedA.audioClips == originalA.audioClips)
        #expect(loadedA.playbackState == originalA.playbackState)
        #expect(loadedA.recLaneID == originalA.recLaneID)

        // Args phức hợp phải giữ đúng kiểu, không bị chuyển thành string.
        let cue1 = try #require(loadedA.cues.first)
        #expect(cue1.args == [.int(1), .string("hello"), .float(0.75)])
        #expect(cue1.releaseArgs == nil)
        let cue2 = try #require(loadedA.cues.dropFirst().first)
        #expect(cue2.mode == .piano)
        #expect(cue2.releaseArgs == [.int(0)])
    }

    @Test("Save/load 10 vòng liên tiếp: serialization ổn định")
    func repeatedRoundTrips() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("hscontrol-cycle-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("show.hsc")

        let store = ProjectStore()
        // Chuẩn hoá một lần (migration gán recLaneID), sau đó phải bất biến tuyệt đối.
        var current = try store.decode(try store.encode(makeRichProject()))
        let firstEncoding = try store.encode(current)

        for iteration in 0..<10 {
            try store.save(current, to: url)
            let loaded = try store.load(from: url)
            #expect(loaded == current, "vòng \(iteration) làm đổi dữ liệu")
            current = loaded
        }

        // Byte-for-byte giống nhau: không có field nào tự sinh lại mỗi lần encode.
        #expect(try store.encode(current) == firstEncoding, "encoding không ổn định")
    }

    @Test("UUID được giữ nguyên, không sinh mới khi load")
    func uuidsPreserved() throws {
        let store = ProjectStore()
        let original = makeRichProject()
        let loaded = try store.decode(try store.encode(original))

        let originalCueIDs = original.songs.flatMap { $0.cues.map(\.id) }
        let loadedCueIDs = loaded.songs.flatMap { $0.cues.map(\.id) }
        #expect(loadedCueIDs == originalCueIDs)

        let originalPlacementIDs = original.songs.flatMap { $0.placements.map(\.id) }
        let loadedPlacementIDs = loaded.songs.flatMap { $0.placements.map(\.id) }
        #expect(loadedPlacementIDs == originalPlacementIDs)

        let originalClipIDs = original.songs.flatMap { $0.audioClips.map(\.id) }
        let loadedClipIDs = loaded.songs.flatMap { $0.audioClips.map(\.id) }
        #expect(loadedClipIDs == originalClipIDs)

        let originalLaneIDs = original.songs.flatMap { $0.lanes.map(\.id) }
        let loadedLaneIDs = loaded.songs.flatMap { $0.lanes.map(\.id) }
        #expect(loadedLaneIDs == originalLaneIDs)
    }

    @Test("Thứ tự Bài và thứ tự cue/placement được giữ")
    func orderingPreserved() throws {
        var project = Project.empty()
        let names = ["Zulu", "Alpha", "Mike"]
        project.songs = names.map { Folder(name: $0) }
        project.activeSongID = project.songs[1].id

        var folder = project.songs[0]
        let frames = [900, 100, 500, 300]
        folder.cues = frames.map { CueDefinition(name: "C\($0)", address: "/c/\($0)") }
        folder.placements = zip(folder.cues, frames).map {
            CuePlacement(cueID: $0.0.id, frame: $0.1, laneName: "R1")
        }
        project.songs[0] = folder

        let store = ProjectStore()
        let loaded = try store.decode(try store.encode(project))

        #expect(loaded.songs.map(\.name) == names, "thứ tự Bài phải giữ nguyên")
        #expect(loaded.activeSongID == project.activeSongID)
        // Thứ tự lưu trữ giữ nguyên; flattenedCues mới sắp xếp.
        #expect(loaded.songs[0].placements.map(\.frame) == frames)
        #expect(loaded.songs[0].flattenedCues().map(\.placement.frame) == [100, 300, 500, 900])
    }

    @Test("Ghi đè nhiều lần không để lại file tạm")
    func noTempFilesLeftBehind() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("hscontrol-temp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("show.hsc")

        let store = ProjectStore()
        var project = Project.empty()
        for index in 0..<5 {
            project.settings.masterVolume = Double(index) / 10
            try store.save(project, to: url)
        }

        let contents = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(contents == ["show.hsc"], "còn file lạ: \(contents)")
    }

    @Test("File bị cắt cụt khi crash: load throw, không trả project hỏng")
    func truncatedFileFailsCleanly() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("hscontrol-trunc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("show.hsc")

        let store = ProjectStore()
        try store.save(makeRichProject(), to: url)

        let full = try Data(contentsOf: url)
        // Mô phỏng ghi dở: cắt còn 40% file.
        try full.prefix(full.count * 4 / 10).write(to: url)

        #expect(throws: (any Error).self) {
            _ = try store.load(from: url)
        }
    }

    @Test("Migration chuẩn hoá recLaneID đúng một lần rồi ổn định")
    func migrationNormalizesOnce() throws {
        let store = ProjectStore()
        var project = Project.empty()
        // Bài chưa có recLaneID (nil) — migration phải gán lane R mặc định.
        project.songs[0].recLaneID = nil

        let once = try store.decode(try store.encode(project))
        let twice = try store.decode(try store.encode(once))

        #expect(once.songs[0].recLaneID != nil, "migration phải gán recLaneID")
        #expect(once.songs[0].recLaneID == once.songs[0].lanes.first { $0.kind == .record }?.id)
        #expect(twice == once, "lần load thứ hai không được đổi gì nữa")
    }

    @Test("File rỗng và file chỉ có {} đều không crash")
    func emptyFileHandled() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("hscontrol-empty-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ProjectStore()

        let empty = directory.appendingPathComponent("empty.hsc")
        try Data().write(to: empty)
        #expect(throws: (any Error).self) { _ = try store.load(from: empty) }

        // `{}` là project tối thiểu hợp lệ: decode chịu lỗi cho ra defaults.
        let minimal = directory.appendingPathComponent("minimal.hsc")
        try Data("{}".utf8).write(to: minimal)
        let loaded = try store.load(from: minimal)
        #expect(loaded.schemaVersion == Project.currentSchemaVersion)
        #expect(loaded.songs.isEmpty)
    }
}

/// Cách ly giữa các Bài và copy/paste xuyên Bài.
@Suite("Cross-song isolation and clipboard")
struct CrossSongIsolationTests {

    private func folderWithAudio(name: String) -> (Folder, Song) {
        let lane = Lane(name: "A1", kind: .audio)
        var folder = Folder(name: name, lanes: [lane])
        let song = Song(name: "\(name).wav", duration: 60, sampleRate: 48_000, channelCount: 2)
        folder.audioClips = [AudioClip(
            songID: song.id, laneID: lane.id, type: .music,
            timelineStart: 0, sourceStart: 0, sourceEnd: 60
        )]
        return (folder, song)
    }

    @Test("Sửa Bài A không ảnh hưởng Bài B")
    func editsDoNotLeak() {
        let (folderA, songA) = folderWithAudio(name: "A")
        let (folderB, songB) = folderWithAudio(name: "B")
        var project = Project(
            library: [songA, songB],
            songs: [folderA, folderB],
            activeSongID: folderA.id
        )

        var a = try! #require(project.activeFolder)
        let cue = CueDefinition(name: "A1", address: "/a/1")
        a.cues.append(cue)
        a.placements.append(CuePlacement(cueID: cue.id, frame: 100, laneName: "R1"))
        a.audioClips[0].volume = 0.25
        project.updateFolder(a)

        let loadedB = project.folder(withID: folderB.id)!
        #expect(loadedB.cues.isEmpty)
        #expect(loadedB.placements.isEmpty)
        #expect(loadedB.audioClips.count == 1)
        #expect(loadedB.audioClips[0].volume == 1.0, "Bài B không được đổi volume theo A")
        #expect(loadedB.audioClips[0].id == folderB.audioClips[0].id)
    }

    @Test("Copy audio sang Bài B tạo instance, không tạo file")
    func copyAudioCreatesInstance() {
        let (folderA, songA) = folderWithAudio(name: "A")
        var project = Project(library: [songA], songs: [folderA], activeSongID: folderA.id)

        let libraryCountBefore = project.library.count
        let sourceClip = folderA.audioClips[0]

        // Paste sang Bài mới: dùng đúng duplicated(atTimelineStart:) như UI.
        var folderB = Folder(name: "B")
        let laneB = folderB.lanes.first { $0.kind == .audio }!.id
        var copy = sourceClip.duplicated(atTimelineStart: 10)
        copy.laneID = laneB
        folderB.audioClips = [copy]
        project.songs.append(folderB)

        #expect(project.library.count == libraryCountBefore, "Paste không được thêm file vào Library")
        #expect(copy.songID == sourceClip.songID, "Phải trỏ cùng file nguồn")
        #expect(copy.id != sourceClip.id, "Instance phải có ID riêng")
        #expect(copy.timelineStart == 10)
        #expect(copy.sourceStart == sourceClip.sourceStart)
    }

    @Test("Xoá Bài A: Library vẫn giữ audio")
    func deleteFolderKeepsLibrary() {
        let (folderA, songA) = folderWithAudio(name: "A")
        let (folderB, songB) = folderWithAudio(name: "B")
        var project = Project(library: [songA, songB], songs: [folderA, folderB], activeSongID: folderA.id)

        project.removeFolder(id: folderA.id)

        #expect(project.library.map(\.id) == [songA.id, songB.id])
        #expect(project.songs.count == 1)
        #expect(project.songs[0].id == folderB.id)
        #expect(project.activeSongID == folderB.id, "activeSongID phải chuyển sang Bài còn lại")
    }

    @Test("Copy cue sang Bài khác: UUID mới, không đụng placement của Bài nguồn")
    func copyCueIsolated() {
        var folderA = Folder(name: "A")
        let cue = CueDefinition(
            name: "C1", address: "/composition/layers/1/clips/1/connect",
            args: [.int(1)], mode: .trigger
        )
        folderA.cues = [cue]
        folderA.placements = [CuePlacement(cueID: cue.id, frame: 100, laneName: "R1")]

        var folderB = Folder(name: "B")

        // Mô phỏng pasteSelection(): definition mới + placement mới.
        var newDefinition = folderA.cues[0]
        newDefinition.id = UUID()
        folderB.cues.append(newDefinition)
        folderB.placements.append(CuePlacement(
            cueID: newDefinition.id, frame: 150, laneName: "R1"
        ))

        #expect(folderB.cues.count == 1)
        #expect(folderB.cues[0].id != cue.id)
        #expect(folderB.placements[0].cueID == newDefinition.id)
        #expect(folderA.placements[0].frame == 100, "Bài nguồn không được đổi")

        // Sửa cue ở B không ảnh hưởng A.
        folderB.cues[0].args = [.int(0)]
        #expect(folderA.cues[0].args == [.int(1)])
    }

    @Test("Chuyển Bài giữ playhead và view riêng từng Bài")
    func perSongPlayheadAndView() {
        var project = Project.empty()
        var a = project.songs[0]
        a.playbackState = PlaybackState(
            playheadFrame: 450, viewStartSeconds: 10, pixelsPerSecond: 60
        )
        project.updateFolder(a)

        var b = Folder(name: "B")
        b.playbackState = PlaybackState(
            playheadFrame: 0, viewStartSeconds: 0, pixelsPerSecond: 20
        )
        project.songs.append(b)

        #expect(project.folder(withID: a.id)?.playbackState?.playheadFrame == 450)
        #expect(project.folder(withID: b.id)?.playbackState?.playheadFrame == 0)
        #expect(project.folder(withID: a.id)?.playbackState?.pixelsPerSecond == 60)
        #expect(project.folder(withID: b.id)?.playbackState?.pixelsPerSecond == 20)
    }

    @Test("REC lane và bộ đếm float riêng từng Bài")
    func recStateIsolated() {
        var folderA = Folder(name: "A")
        var folderB = Folder(name: "B")
        folderA.recLaneID = folderA.lanes.first { $0.kind == .record }!.id
        folderB.recLaneID = folderB.lanes.filter { $0.kind == .record }.last!.id

        #expect(folderA.recLaneID != folderB.recLaneID)
        // Lane ID thuộc về đúng Bài của nó.
        #expect(folderA.lane(withID: folderA.recLaneID!) != nil)
        #expect(folderB.lane(withID: folderB.recLaneID!) != nil)
        #expect(folderA.lane(withID: folderB.recLaneID!) == nil)
    }
}

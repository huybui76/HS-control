import Testing
import Foundation
@testable import HSControlCore

/// Các ràng buộc kiến trúc phải luôn đúng — test như "hợp đồng" chống hồi quy.
@Suite("Architecture invariants")
struct ArchitectureInvariantTests {

    @Test("Folder không có trường offsetFrames hay mainAudioSongID")
    func folderHasNoBannedFields() throws {
        var folder = Folder(name: "Bài")
        folder.playbackState = PlaybackState(playheadFrame: 120)
        let data = try JSONEncoder().encode(folder)
        let json = String(decoding: data, as: UTF8.self)
        #expect(!json.contains("offsetFrames"))
        #expect(!json.contains("mainAudioSongID"))
        #expect(!json.contains("mainAudioClip"))
    }

    @Test("Song không lưu absolute path làm dữ liệu chính")
    func songUsesBookmark() throws {
        let song = Song(name: "a.wav", bookmark: Data([1, 2, 3]), relativeHint: "a.wav")
        let data = try JSONEncoder().encode(song)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["bookmark"] != nil)
        #expect(json["path"] == nil)
        #expect(json["absolutePath"] == nil)
    }

    @Test("CuePlacement lưu frame nguyên, không lưu giây")
    func cuePlacementUsesFrames() throws {
        let placement = CuePlacement(cueID: UUID(), frame: 1234, laneName: "R1")
        let data = try JSONEncoder().encode(placement)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["frame"] as? Int == 1234)
        #expect(json["seconds"] == nil)
        #expect(json["time"] == nil)
    }

    @Test("Project decode chịu lỗi với file thiếu field")
    func tolerantDecoding() throws {
        let minimal = Data(#"{"schemaVersion":1}"#.utf8)
        let project = try JSONDecoder().decode(Project.self, from: minimal)
        #expect(project.schemaVersion == 1)
        #expect(project.settings.fps == .fps30)
        #expect(project.settings.listenPort == 7000)
        #expect(project.settings.masterVolume == 0.9)
        #expect(project.settings.midiTemplate == "/midi/note/{n}")
    }

    @Test("Folder thiếu lanes vẫn có lane mặc định")
    func folderDefaultsLanes() throws {
        let minimal = Data(#"{"id":"00000000-0000-0000-0000-000000000001","name":"X"}"#.utf8)
        let folder = try JSONDecoder().decode(Folder.self, from: minimal)
        #expect(folder.lanes.contains { $0.kind == .video })
        #expect(folder.lanes.contains { $0.kind == .audio })
        #expect(folder.lanes.contains { $0.kind == .record })
    }

    @Test("Settings default đúng spec")
    func settingsDefaults() {
        let settings = Settings()
        #expect(settings.fps == .fps30)
        #expect(settings.listenPort == 7000)
        #expect(settings.masterVolume == 0.9)
        #expect(settings.midiTemplate == "/midi/note/{n}")
        #expect(settings.recFilter == .connect)
        #expect(settings.playbackEndMode == .infinite)
        #expect(settings.smpteInput == false)
    }

    @Test("Không có Main Audio: mọi clip cùng một kiểu")
    func noSeparateMainAudioType() throws {
        // Music và SFX cùng là AudioClip, chỉ khác classification.
        let lane = Lane(name: "A1", kind: .audio)
        let songID = UUID()
        let music = AudioClip(songID: songID, laneID: lane.id, type: .music, sourceEnd: 10)
        let sfx = AudioClip(songID: songID, laneID: lane.id, type: .sfx, sourceEnd: 10)
        #expect(type(of: music) == type(of: sfx))
        #expect(music.type != sfx.type)
        // Cùng songID -> dùng chung file, không duplicate.
        #expect(music.songID == sfx.songID)
    }

    @Test("Project copy giữa các Bài: clipboard không tạo file mới")
    func clipboardIsReferenceOnly() {
        let lane = Lane(name: "A1", kind: .audio)
        var folder = Folder(name: "Bài", lanes: [lane])
        let songID = UUID()
        let clip = AudioClip(
            songID: songID, laneID: lane.id, type: .music,
            timelineStart: 5, sourceStart: 2, sourceEnd: 8
        )
        folder.audioClips = [clip]

        // Paste sang Bài khác: instance mới nhưng vẫn cùng songID.
        let copy = clip.duplicated(atTimelineStart: 20)
        #expect(copy.id != clip.id)
        #expect(copy.songID == songID)
        #expect(copy.sourceStart == 2)
        folder.audioClips.append(copy)
        #expect(folder.audioClips.count == 2)
    }
}

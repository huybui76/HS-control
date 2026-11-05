import Testing
import Foundation
@testable import HSControlCore

/// Sinh fixture demo (autosave.hsc) để kiểm tra giao diện với dữ liệu thật.
/// Chỉ chạy khi biến môi trường HS_WRITE_FIXTURE=1, nên không ảnh hưởng CI.
@Suite("Demo fixture", .serialized)
struct DemoFixtureTests {

    @Test("Ghi fixture demo nếu được yêu cầu")
    func writeFixture() throws {
        guard ProcessInfo.processInfo.environment["HS_WRITE_FIXTURE"] == "1" else { return }

        let musicURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HS_FIXTURE_MUSIC"] ?? "")
        let sfxURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HS_FIXTURE_SFX"] ?? "")
        guard FileManager.default.fileExists(atPath: musicURL.path),
              FileManager.default.fileExists(atPath: sfxURL.path) else { return }

        func makeSong(_ url: URL) throws -> Song {
            let probe = try AudioProbe.probe(url: url)
            return Song(
                name: url.lastPathComponent,
                bookmark: (try? BookmarkStore.makeBookmark(for: url)) ?? Data(),
                relativeHint: url.path,
                duration: probe.duration,
                sampleRate: probe.sampleRate,
                channelCount: probe.channelCount,
                fileSize: probe.fileSize
            )
        }

        let musicSong = try makeSong(musicURL)
        let sfxSong = try makeSong(sfxURL)

        let lanes = [
            Lane(name: "V1", kind: .video),
            Lane(name: "V2", kind: .video),
            Lane(name: "A1", kind: .audio),
            Lane(name: "A2", kind: .audio),
            Lane(name: "R1", kind: .record),
            Lane(name: "R2", kind: .record)
        ]
        let laneA1 = lanes[2], laneA2 = lanes[3]

        var folder = Folder(name: "Bài 1", color: "#ff8a00", lanes: lanes)
        folder.audioClips = [
            AudioClip(songID: musicSong.id, laneID: laneA1.id, type: .music,
                      timelineStart: 0, sourceStart: 0, sourceEnd: 30, volume: 0.9,
                      fadeIn: 1.5, fadeOut: 2),
            AudioClip(songID: sfxSong.id, laneID: laneA2.id, type: .sfx,
                      timelineStart: 6, sourceStart: 0, sourceEnd: 5),
            AudioClip(songID: sfxSong.id, laneID: laneA2.id, type: .sfx,
                      timelineStart: 26, sourceStart: 0, sourceEnd: 5)
        ]

        let specs: [(frame: Int, name: String, mode: CueMode, duration: Int)] = [
            (30, "L1 C1", .trigger, 0),
            (75, "L1 C2", .trigger, 0),
            (150, "L2 C1", .trigger, 0),
            (240, "Column 1", .trigger, 0),
            (330, "L2 C3", .piano, 60),
            (450, "L1 C4", .trigger, 0),
            (600, "L3 C1", .float, 90),
            (720, "L1 C5", .trigger, 0)
        ]
        for (index, spec) in specs.enumerated() {
            let definition = CueDefinition(
                name: spec.name,
                address: "/composition/layers/\(index % 2 + 1)/clips/\(index + 1)/connect",
                args: [.int(1)],
                mode: spec.mode
            )
            folder.cues.append(definition)
            folder.placements.append(CuePlacement(
                cueID: definition.id,
                frame: spec.frame,
                durationFrames: spec.duration,
                laneName: index % 2 == 0 ? "R1" : "R2"
            ))
        }

        // Bài 2 với nội dung khác để kiểm tra cô lập Bài.
        var folder2 = Folder(name: "Bài 2", color: "#4f8cff", lanes: lanes)
        folder2.audioClips = [
            AudioClip(songID: musicSong.id, laneID: laneA1.id, type: .music,
                      timelineStart: 2, sourceStart: 4, sourceEnd: 20)
        ]
        let cue2 = CueDefinition(
            name: "Second show",
            address: "/composition/layers/1/clips/9/connect",
            args: [.int(1)]
        )
        folder2.cues = [cue2]
        folder2.placements = [CuePlacement(cueID: cue2.id, frame: 360, laneName: "R1")]

        var project = Project(songs: [folder, folder2], activeSongID: folder.id)
        project.library = [musicSong, sfxSong]
        project.settings.fps = .fps30
        project.settings.targets = [
            OSCTarget(name: "Machine 1", host: "127.0.0.1", port: 7001, verified: true),
            OSCTarget(name: "Machine 2", host: "192.168.0.20", port: 7001, isEnabled: false),
            OSCTarget(name: "Machine 3", host: "192.168.0.21", port: 7001, isEnabled: false)
        ]

        AppPaths.ensureDirectories()
        try ProjectStore().save(project, to: AppPaths.autosaveURL)
        // Cũng ghi một .hsc mẫu để thử ⌘O.
        let sampleURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("HSControl-Demo.hsc")
        try ProjectStore().save(project, to: sampleURL)
    }
}

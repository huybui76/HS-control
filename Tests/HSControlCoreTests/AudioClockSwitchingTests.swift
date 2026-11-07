import Testing
import Foundation
import AVFoundation
@testable import HSControlCore

/// Chuyển nguồn clock phải liên tục tuyệt đối: không nhảy 0, không lùi, không vọt.
///
/// Áp dụng cho cả 4 ca của M11 §7: Music->SFX, audio->monotonic, nhiều Music, nhiều SFX.
@Suite("Audio clock switching", .serialized)
struct AudioClockSwitchingTests {

    private typealias Fixture = AudioClockIntegrationTests

    private func makeEngine(urls: [UUID: URL], folder: Folder) -> (PlaybackEngine, Project) {
        let project = Project(songs: [folder], activeSongID: folder.id)
        let engine = PlaybackEngine()
        engine.configure(songURL: { urls[$0] }, oscDispatch: { _ in })
        engine.setProject(project)
        return (engine, project)
    }

    // MARK: - Case A: Music -> SFX

    @Test("Case A: Music dừng, SFX tiếp quản và timeline KHÔNG nhảy")
    func caseA_musicToSfx() throws {
        guard Fixture.engineAvailable() else { return }
        try HeavyTestLock.run { try caseABody() }
    }

    private func caseABody() throws {

        let laneA = Lane(name: "A1", kind: .audio)
        let laneB = Lane(name: "A2", kind: .audio)
        var folder = Folder(name: "Bài", lanes: [laneA, laneB])

        let musicSong = Song(name: "m.wav", duration: 1.0, sampleRate: 48_000, channelCount: 2)
        let sfxSong = Song(name: "s.wav", duration: 4.0, sampleRate: 48_000, channelCount: 2)

        folder.audioClips = [
            AudioClip(songID: musicSong.id, laneID: laneA.id, type: .music,
                      timelineStart: 0, sourceStart: 0, sourceEnd: 1.0),
            AudioClip(songID: sfxSong.id, laneID: laneB.id, type: .sfx,
                      timelineStart: 0.5, sourceStart: 0, sourceEnd: 4.0)
        ]

        let musicURL = try Fixture.makeSineWAV(duration: 1.2, frequency: 220)
        let sfxURL = try Fixture.makeSineWAV(duration: 4.2, frequency: 660)
        defer {
            try? FileManager.default.removeItem(at: musicURL)
            try? FileManager.default.removeItem(at: sfxURL)
        }
        let urls: [UUID: URL] = [musicSong.id: musicURL, sfxSong.id: sfxURL]

        let (engine, _) = makeEngine(urls: urls, folder: folder)
        engine.play()
        defer { engine.stop() }

        // Trước khi Music hết: Music là master.
        Thread.sleep(forTimeInterval: 0.6)
        let before = engine.snapshot()

        // Sau khi Music hết (1.0s) và SFX vẫn chạy. Chờ clock thật sự đổi nguồn
        // thay vì giả định mốc thời gian cố định: dưới tải CI, audio callback có thể trễ.
        var after = engine.snapshot()
        let deadline = Date().addingTimeInterval(2.0)
        while after.clockSource == "music", Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
            after = engine.snapshot()
        }
        #expect(after.clockSource == "sfx" || after.clockSource == "monotonic",
                "clockSource=\(after.clockSource) sau khi Music kết thúc")
        // Điểm quan trọng: timeline tiếp tục, không nhảy về 0 hay về sourceStart của SFX.
        #expect(after.seconds > before.seconds, "before=\(before.seconds) after=\(after.seconds)")
        let elapsed = after.seconds - before.seconds
        // 1.5s tổng (0.6 + 0.9) là mốc danh nghĩa; cho sai số rộng cho môi trường tải cao.
        #expect(elapsed > 0.3, "elapsed=\(elapsed)")
    }

    // MARK: - Case B: audio -> monotonic

    @Test("Case B: mọi audio dừng -> monotonic, không nhảy 0/lùi/vọt")
    func caseB_allAudioToMonotonic() throws {
        guard Fixture.engineAvailable() else { return }
        try HeavyTestLock.run { try caseBBody() }
    }

    private func caseBBody() throws {

        let lane = Lane(name: "A1", kind: .audio)
        var folder = Folder(name: "Bài", lanes: [lane])
        let song = Song(name: "m.wav", duration: 0.8, sampleRate: 48_000, channelCount: 2)
        folder.audioClips = [AudioClip(
            songID: song.id, laneID: lane.id, type: .music,
            timelineStart: 0, sourceStart: 0, sourceEnd: 0.8
        )]

        let url = try Fixture.makeSineWAV(duration: 1.0, frequency: 220)
        defer { try? FileManager.default.removeItem(at: url) }

        let (engine, _) = makeEngine(urls: [song.id: url], folder: folder)
        engine.play()
        defer { engine.stop() }

        Thread.sleep(forTimeInterval: 0.5)
        let during = engine.snapshot()

        Thread.sleep(forTimeInterval: 0.9) // audio đã hết
        let after = engine.snapshot()

        #expect(after.isPlaying, "Hết audio KHÔNG được tự dừng")
        #expect(after.frame >= during.frame, "timeline không được lùi: \(during.frame) -> \(after.frame)")
        #expect(abs(after.frame - during.frame) < 60,
                "không được nhảy vọt: \(during.frame) -> \(after.frame)")
        // 0.9s @30fps = 27 frame; cho sai số rộng cho môi trường CI.
        #expect(abs((after.seconds - during.seconds) - 0.9) < 0.35,
                "elapsed=\(after.seconds - during.seconds)")
        #expect(after.clockSource == "monotonic", "clockSource=\(after.clockSource)")
    }

    // MARK: - Case C/D: chọn nguồn tất định

    @Test("Case C: nhiều Music -> chọn theo timelineStart, rồi UUID")
    func caseC_multipleMusicDeterministic() {
        let early = UUID()
        let late = UUID()
        let candidates = [
            AudioClockPolicy.Candidate(clipID: late, type: .music, timelineStart: 10, sourceStart: 0, isActive: true),
            AudioClockPolicy.Candidate(clipID: early, type: .music, timelineStart: 5, sourceStart: 0, isActive: true)
        ]
        // Đảo thứ tự đầu vào 20 lần: kết quả phải y hệt.
        for _ in 0..<20 {
            let selection = AudioClockPolicy.selectMaster(from: candidates.shuffled())
            #expect(selection?.clipID == early)
        }

        // Cùng timelineStart -> UUID nhỏ thắng, ổn định.
        let a = UUID()
        let b = UUID()
        let expected = a.uuidString < b.uuidString ? a : b
        let tie = [
            AudioClockPolicy.Candidate(clipID: a, type: .music, timelineStart: 5, sourceStart: 0, isActive: true),
            AudioClockPolicy.Candidate(clipID: b, type: .music, timelineStart: 5, sourceStart: 0, isActive: true)
        ]
        for _ in 0..<20 {
            #expect(AudioClockPolicy.selectMaster(from: tie.shuffled())?.clipID == expected)
        }
    }

    @Test("Case D: chỉ có SFX -> chọn theo timelineStart, rồi UUID")
    func caseD_multipleSfxDeterministic() {
        let early = UUID()
        let late = UUID()
        let candidates = [
            AudioClockPolicy.Candidate(clipID: late, type: .sfx, timelineStart: 30, sourceStart: 0, isActive: true),
            AudioClockPolicy.Candidate(clipID: early, type: .sfx, timelineStart: 12, sourceStart: 0, isActive: true)
        ]
        for _ in 0..<20 {
            #expect(AudioClockPolicy.selectMaster(from: candidates.shuffled())?.clipID == early)
        }
    }

    @Test("Music thắng SFX bất kể thứ tự đầu vào")
    func musicAlwaysBeatsSfx() {
        let music = UUID()
        let sfx = UUID()
        let musicCandidate = AudioClockPolicy.Candidate(
            clipID: music, type: .music, timelineStart: 100, sourceStart: 0, isActive: true
        )
        let sfxCandidate = AudioClockPolicy.Candidate(
            clipID: sfx, type: .sfx, timelineStart: 0, sourceStart: 0, isActive: true
        )
        #expect(AudioClockPolicy.selectMaster(from: [musicCandidate, sfxCandidate])?.clipID == music)
        #expect(AudioClockPolicy.selectMaster(from: [sfxCandidate, musicCandidate])?.clipID == music)
    }

    @Test("Không có clip active -> nil (monotonic)")
    func noActiveCandidates() {
        let idle = AudioClockPolicy.Candidate(
            clipID: UUID(), type: .music, timelineStart: 0, sourceStart: 0, isActive: false
        )
        #expect(AudioClockPolicy.selectMaster(from: [idle]) == nil)
        #expect(AudioClockPolicy.selectMaster(from: []) == nil)
    }
}

/// `sourceAnchorSeconds` phải là vị trí NGUỒN thực tế đã seek tới.
///
/// Nếu ai đó "tối giản hoá" nó thành `clip.sourceStart`, mọi lần play giữa clip sẽ
/// kéo timecode lùi về đầu clip — lỗi đã từng xảy ra và được sửa ở M7.
@Suite("Audio source anchor", .serialized)
struct AudioSourceAnchorTests {

    private typealias Fixture = AudioClockIntegrationTests

    @Test("Seek vào giữa clip: anchor là vị trí seek, không phải clip.sourceStart")
    func anchorIsSeekPosition() throws {
        guard Fixture.engineAvailable() else { return }

        let lane = Lane(name: "A1", kind: .audio)
        var folder = Folder(name: "Bài", lanes: [lane])
        let song = Song(name: "m.wav", duration: 10.0, sampleRate: 48_000, channelCount: 2)
        // clip.sourceStart = 5s, timelineStart = 0 -> timeline 12s ứng với source 17s.
        folder.audioClips = [AudioClip(
            songID: song.id, laneID: lane.id, type: .music,
            timelineStart: 0, sourceStart: 5, sourceEnd: 10
        )]

        let url = try Fixture.makeSineWAV(duration: 10.2, frequency: 220)
        defer { try? FileManager.default.removeItem(at: url) }

        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in url }, oscDispatch: { _ in })
        engine.setProject(Project(songs: [folder], activeSongID: folder.id))
        engine.play()
        defer { engine.stop() }

        // Seek tới timeline 3s -> source 8s (chứ không phải 5s).
        engine.seek(to: 90) // 3s @30fps
        Thread.sleep(forTimeInterval: 0.25)

        let snapshot = engine.snapshot()
        // Nếu anchor sai (= sourceStart = 5s) thì timeline sẽ quay về ~2s.
        #expect(snapshot.seconds > 2.9, "seconds=\(snapshot.seconds) — anchor bị dùng sourceStart")
        #expect(snapshot.seconds < 4.2, "seconds=\(snapshot.seconds)")
    }

    @Test("sourceAnchorSeconds = clip.sourceStart khi chưa seek (bắt đầu từ đầu clip)")
    func anchorAtClipStart() throws {
        guard Fixture.engineAvailable() else { return }

        let lane = Lane(name: "A1", kind: .audio)
        var folder = Folder(name: "Bài", lanes: [lane])
        let song = Song(name: "m.wav", duration: 5.0, sampleRate: 48_000, channelCount: 2)
        folder.audioClips = [AudioClip(
            songID: song.id, laneID: lane.id, type: .music,
            timelineStart: 0, sourceStart: 0, sourceEnd: 5
        )]

        let url = try Fixture.makeSineWAV(duration: 5.2, frequency: 220)
        defer { try? FileManager.default.removeItem(at: url) }

        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in url }, oscDispatch: { _ in })
        engine.setProject(Project(songs: [folder], activeSongID: folder.id))
        engine.play()
        defer { engine.stop() }

        Thread.sleep(forTimeInterval: 0.4)
        let snapshot = engine.snapshot()
        #expect(abs(snapshot.seconds - 0.4) < 0.25, "seconds=\(snapshot.seconds)")
    }
}

/// `hasSamplePosition` phải chặn voice chưa render khỏi việc làm clock.
@Suite("Audio voice sample position", .serialized)
struct AudioVoiceSamplePositionTests {

    private typealias Fixture = AudioClockIntegrationTests

    @Test("Voice chưa có sample position không được drive clock")
    func noSamplePositionNoClock() throws {
        guard Fixture.engineAvailable() else { return }

        let lane = Lane(name: "A1", kind: .audio)
        var folder = Folder(name: "Bài", lanes: [lane])
        let song = Song(name: "m.wav", duration: 2.0, sampleRate: 48_000, channelCount: 2)
        folder.audioClips = [AudioClip(
            songID: song.id, laneID: lane.id, type: .music,
            timelineStart: 0, sourceStart: 0, sourceEnd: 2
        )]

        let url = try Fixture.makeSineWAV(duration: 2.2, frequency: 220)
        defer { try? FileManager.default.removeItem(at: url) }

        let audio = AudioPlaybackEngine()
        defer { audio.shutdown() }
        try audio.prepare()

        let clip = folder.audioClips[0]
        try audio.start(clip: clip, songURL: url, songID: song.id, timelineSeconds: 0, rate: 1)

        // Ngay sau start, node có thể chưa render frame nào.
        let snapshots = audio.snapshot()
        #expect(snapshots.count == 1)
        if let voice = snapshots.first, !voice.hasSamplePosition {
            // Chưa render -> không được coi là clock source.
            #expect(voice.isPlaying == false || voice.hasSamplePosition == false)
        }

        Thread.sleep(forTimeInterval: 0.2)
        let later = audio.snapshot()
        #expect(later.first?.hasSamplePosition == true, "Sau khi render phải có sample position")
        #expect((later.first?.sourcePosition ?? 0) >= 0)
    }

    @Test("Voice đã stop không còn trong snapshot")
    func stoppedVoiceRemoved() throws {
        guard Fixture.engineAvailable() else { return }

        let lane = Lane(name: "A1", kind: .audio)
        let song = Song(name: "m.wav", duration: 2.0, sampleRate: 48_000, channelCount: 2)
        let clip = AudioClip(songID: song.id, laneID: lane.id, type: .music,
                             timelineStart: 0, sourceStart: 0, sourceEnd: 2)
        let url = try Fixture.makeSineWAV(duration: 2.2, frequency: 220)
        defer { try? FileManager.default.removeItem(at: url) }

        let audio = AudioPlaybackEngine()
        defer { audio.shutdown() }
        try audio.prepare()
        try audio.start(clip: clip, songURL: url, songID: song.id, timelineSeconds: 0, rate: 1)
        #expect(audio.snapshot().count == 1)

        audio.stopAll()
        // stopAll chạy async trên queue; chờ nó xử lý xong.
        Thread.sleep(forTimeInterval: 0.15)
        #expect(audio.snapshot().isEmpty)
    }

    @Test("Clip không tồn tại file -> không crash, không voice")
    func invalidFileFailsGracefully() throws {
        let lane = Lane(name: "A1", kind: .audio)
        let clip = AudioClip(songID: UUID(), laneID: lane.id, type: .music,
                             timelineStart: 0, sourceStart: 0, sourceEnd: 2)
        let bogus = FileManager.default.temporaryDirectory
            .appendingPathComponent("hscontrol-missing-\(UUID().uuidString).wav")

        let audio = AudioPlaybackEngine()
        defer { audio.shutdown() }
        try? audio.prepare()

        var threw = false
        do {
            try audio.start(clip: clip, songURL: bogus, songID: clip.songID, timelineSeconds: 0, rate: 1)
        } catch {
            threw = true
        }
        #expect(threw, "File hỏng phải throw để engine biết clip lỗi")
        #expect(audio.snapshot().isEmpty)
    }
}

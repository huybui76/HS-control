import Testing
import Foundation
import AVFoundation
@testable import HSControlCore

/// Test tích hợp audio thật: sinh file WAV, chạy engine thật, kiểm tra timecode.
/// Nếu máy không có audio output, test tự skip thay vì fail.
@Suite("Audio clock integration", .serialized)
struct AudioClockIntegrationTests {

    // MARK: - Fixtures

    static func makeSineWAV(duration: Double, frequency: Double, sampleRate: Double = 48_000) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("hscontrol-audio-\(UUID().uuidString).wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        // Phải đóng writer trước khi đọc lại: nếu không header file còn 0 frame.
        try autoreleasepool {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true
            ])
            let frames = AVAudioFrameCount(duration * sampleRate)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            buffer.frameLength = frames
            let step = 2 * Double.pi * frequency / sampleRate
            for frame in 0..<Int(frames) {
                let value = Float(sin(Double(frame) * step) * 0.1)
                buffer.floatChannelData![0][frame] = value
                buffer.floatChannelData![1][frame] = value
            }
            try file.write(from: buffer)
        }
        return url
    }

    static func engineAvailable() -> Bool {
        let engine = AudioPlaybackEngine()
        do {
            try engine.prepare()
            let running = engine.isRunning
            engine.shutdown()
            return running
        } catch {
            engine.shutdown()
            return false
        }
    }

    // MARK: - Tests

    @Test("Music vẫn là master khi SFX bắt đầu giữa timeline")
    func musicStaysMasterWhenSfxStarts() throws {
        guard Self.engineAvailable() else { return }

        let laneA1 = Lane(name: "A1", kind: .audio)
        let laneA2 = Lane(name: "A2", kind: .audio)
        var folder = Folder(name: "Bài", lanes: [laneA1, laneA2])

        let musicSong = Song(name: "music.wav", duration: 2.0, sampleRate: 48_000, channelCount: 2)
        let sfxSong = Song(name: "sfx.wav", duration: 2.0, sampleRate: 48_000, channelCount: 2)

        let music = AudioClip(
            songID: musicSong.id, laneID: laneA1.id, type: .music,
            timelineStart: 0, sourceStart: 0, sourceEnd: 2.0
        )
        let sfx = AudioClip(
            songID: sfxSong.id, laneID: laneA2.id, type: .sfx,
            timelineStart: 0.6, sourceStart: 0, sourceEnd: 2.0
        )
        folder.audioClips = [music, sfx]

        var project = Project(songs: [folder], activeSongID: folder.id)
        project.library = [musicSong, sfxSong]

        let musicURL = try Self.makeSineWAV(duration: 2.2, frequency: 220)
        let sfxURL = try Self.makeSineWAV(duration: 2.2, frequency: 660)
        defer {
            try? FileManager.default.removeItem(at: musicURL)
            try? FileManager.default.removeItem(at: sfxURL)
        }

        let urls: [UUID: URL] = [musicSong.id: musicURL, sfxSong.id: sfxURL]
        let engine = PlaybackEngine()
        engine.configure(songURL: { urls[$0] }, oscDispatch: { _ in })
        engine.setProject(project)
        engine.play()

        defer { engine.stop() }

        // Chờ tới sau khi SFX đã bắt đầu (0.6s) nhưng Music còn chạy.
        Thread.sleep(forTimeInterval: 1.0)

        let snapshot = engine.snapshot()
        #expect(snapshot.clockSource == "music", "Music phải giữ master, không nhường SFX")

        // Timecode phải xấp xỉ 1.0s (30 fps -> 30 frame), sai số rộng cho môi trường thật.
        #expect(abs(Double(snapshot.frame) - 30) < 12, "frame=\(snapshot.frame)")
    }

    @Test("Music kết thúc, SFX tiếp tục giữ timecode liên tục")
    func musicEndSfxHandoffKeepsTimecode() throws {
        guard Self.engineAvailable() else { return }

        let laneA1 = Lane(name: "A1", kind: .audio)
        let laneA2 = Lane(name: "A2", kind: .audio)
        var folder = Folder(name: "Bài", lanes: [laneA1, laneA2])

        let musicSong = Song(name: "music.wav", duration: 1.0, sampleRate: 48_000, channelCount: 2)
        let sfxSong = Song(name: "sfx.wav", duration: 3.0, sampleRate: 48_000, channelCount: 2)

        let music = AudioClip(
            songID: musicSong.id, laneID: laneA1.id, type: .music,
            timelineStart: 0, sourceStart: 0, sourceEnd: 1.0
        )
        let sfx = AudioClip(
            songID: sfxSong.id, laneID: laneA2.id, type: .sfx,
            timelineStart: 0.5, sourceStart: 0, sourceEnd: 3.0
        )
        folder.audioClips = [music, sfx]

        var project = Project(songs: [folder], activeSongID: folder.id)
        project.library = [musicSong, sfxSong]

        let musicURL = try Self.makeSineWAV(duration: 1.2, frequency: 220)
        let sfxURL = try Self.makeSineWAV(duration: 3.2, frequency: 660)
        defer {
            try? FileManager.default.removeItem(at: musicURL)
            try? FileManager.default.removeItem(at: sfxURL)
        }

        let urls: [UUID: URL] = [musicSong.id: musicURL, sfxSong.id: sfxURL]
        let engine = PlaybackEngine()
        engine.configure(songURL: { urls[$0] }, oscDispatch: { _ in })
        engine.setProject(project)
        engine.play()
        defer { engine.stop() }

        // Sau 1.5s: Music đã kết thúc tại 1.0s, SFX vẫn chạy tới 3.5s.
        Thread.sleep(forTimeInterval: 1.6)

        let snapshot = engine.snapshot()
        #expect(snapshot.clockSource == "sfx", "Sau khi Music hết, SFX phải là master")
        // Không được reset: phải xấp xỉ 1.6s chứ không phải 0 hay 0.5s (sourceStart của SFX).
        #expect(abs(snapshot.seconds - 1.6) < 0.25, "seconds=\(snapshot.seconds)")
    }

    @Test("Mute Music không làm timecode nhảy")
    func muteDoesNotJumpTimecode() throws {
        guard Self.engineAvailable() else { return }

        let lane = Lane(name: "A1", kind: .audio)
        let song = Song(name: "music.wav", duration: 3.0, sampleRate: 48_000, channelCount: 2)
        var folder = Folder(name: "Bài", lanes: [lane])
        let music = AudioClip(
            songID: song.id, laneID: lane.id, type: .music,
            timelineStart: 0, sourceStart: 0, sourceEnd: 3.0
        )
        folder.audioClips = [music]
        var project = Project(songs: [folder], activeSongID: folder.id)
        project.library = [song]

        let url = try Self.makeSineWAV(duration: 3.2, frequency: 220)
        defer { try? FileManager.default.removeItem(at: url) }

        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in url }, oscDispatch: { _ in })
        engine.setProject(project)
        engine.play()
        defer { engine.stop() }

        Thread.sleep(forTimeInterval: 0.8)
        let before = engine.snapshot()
        #expect(before.clockSource == "music")

        // Mute: chỉ đổi gain.
        var muted = folder
        muted.audioClips[0].isMuted = true
        engine.updateActiveFolder(muted)

        Thread.sleep(forTimeInterval: 0.4)
        let after = engine.snapshot()
        #expect(after.clockSource == "music", "Mute không được làm mất clock source")
        #expect(after.frame > before.frame, "Timecode phải tiếp tục chạy")
        let elapsed = after.seconds - before.seconds
        #expect(abs(elapsed - 0.4) < 0.2, "elapsed=\(elapsed)")
    }

    @Test("Seek 20 lần khi đang phát không drift")
    func repeatedSeekNoDrift() throws {
        guard Self.engineAvailable() else { return }

        let lane = Lane(name: "A1", kind: .audio)
        let song = Song(name: "music.wav", duration: 5.0, sampleRate: 48_000, channelCount: 2)
        var folder = Folder(name: "Bài", lanes: [lane])
        folder.audioClips = [AudioClip(
            songID: song.id, laneID: lane.id, type: .music,
            timelineStart: 0, sourceStart: 0, sourceEnd: 5.0
        )]
        var project = Project(songs: [folder], activeSongID: folder.id)
        project.library = [song]

        let url = try Self.makeSineWAV(duration: 5.2, frequency: 220)
        defer { try? FileManager.default.removeItem(at: url) }

        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in url }, oscDispatch: { _ in })
        engine.setProject(project)
        engine.play()
        defer { engine.stop() }

        for _ in 0..<20 {
            engine.seek(to: 90) // 3s
            Thread.sleep(forTimeInterval: 0.02)
        }
        engine.seek(to: 90)
        Thread.sleep(forTimeInterval: 0.05)

        let snapshot = engine.snapshot()
        #expect(abs(Double(snapshot.frame) - 90) < 2, "frame=\(snapshot.frame)")
    }
}

import Testing
import Foundation
import AVFoundation
@testable import HSControlCore

/// Luồng show đầy đủ, không UI: import Library -> đặt clip -> chạy -> cue -> lưu/mở.
/// Dùng file WAV thật và engine thật (audio tự skip nếu máy không có output).
@Suite("Show flow integration", .serialized)
struct ShowFlowIntegrationTests {

    // MARK: - Fixtures

    private static func makeWAV(seconds: Double, frequency: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("hs-show-\(UUID().uuidString).wav")
        let sampleRate = 48_000.0
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        try autoreleasepool {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true
            ])
            let frames = AVAudioFrameCount(seconds * sampleRate)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            buffer.frameLength = frames
            let step = 2 * Double.pi * frequency / sampleRate
            for frame in 0..<Int(frames) {
                let value = Float(sin(Double(frame) * step) * 0.2)
                buffer.floatChannelData![0][frame] = value
                buffer.floatChannelData![1][frame] = value
            }
            try file.write(from: buffer)
        }
        return url
    }

    private static func audioAvailable() -> Bool {
        AudioPlaybackEngine.isHardwareAvailable()
    }

    // MARK: - Test

    @Test("Luồng show: library -> clip -> play -> cue -> save/load")
    func fullShowFlow() throws {
        let musicURL = try Self.makeWAV(seconds: 3.0, frequency: 220)
        let sfxURL = try Self.makeWAV(seconds: 1.0, frequency: 880)
        defer {
            try? FileManager.default.removeItem(at: musicURL)
            try? FileManager.default.removeItem(at: sfxURL)
        }

        // 1) Import Library (probe metadata thật).
        let musicProbe = try AudioProbe.probe(url: musicURL)
        let sfxProbe = try AudioProbe.probe(url: sfxURL)
        #expect(abs(musicProbe.duration - 3.0) < 0.05)
        #expect(musicProbe.channelCount == 2)

        let music = Song(
            name: musicURL.lastPathComponent,
            duration: musicProbe.duration,
            sampleRate: musicProbe.sampleRate,
            channelCount: musicProbe.channelCount,
            fileSize: musicProbe.fileSize
        )
        let sfx = Song(
            name: sfxURL.lastPathComponent,
            duration: sfxProbe.duration,
            sampleRate: sfxProbe.sampleRate,
            channelCount: sfxProbe.channelCount,
            fileSize: sfxProbe.fileSize
        )

        // 2) Bài với 2 clip: Music 0..3s, SFX 2.2..3.2s.
        let laneA1 = Lane(name: "A1", kind: .audio)
        let laneA2 = Lane(name: "A2", kind: .audio)
        var folder = Folder(name: "Show", lanes: [laneA1, laneA2])
        folder.audioClips = [
            AudioClip(songID: music.id, laneID: laneA1.id, type: .music,
                      timelineStart: 0, sourceStart: 0, sourceEnd: musicProbe.duration),
            AudioClip(songID: sfx.id, laneID: laneA2.id, type: .sfx,
                      timelineStart: 2.2, sourceStart: 0, sourceEnd: sfxProbe.duration)
        ]

        // 3) Cue trigger tại 0.5s và 2.5s (frame 15, 75 @30fps).
        for frame in [15, 75] {
            let definition = CueDefinition(
                name: "Cue \(frame)",
                address: "/composition/layers/1/clips/\(frame == 15 ? 1 : 2)/connect",
                args: [.int(1)]
            )
            folder.cues.append(definition)
            folder.placements.append(CuePlacement(cueID: definition.id, frame: frame, laneName: "R1"))
        }

        var project = Project(songs: [folder], activeSongID: folder.id)
        project.library = [music, sfx]
        project.settings.fps = .fps30

        // 4) Chạy engine với URL thật.
        let urls: [UUID: URL] = [music.id: musicURL, sfx.id: sfxURL]
        let collector = ShowMessageCollector()
        let engine = PlaybackEngine()
        engine.configure(songURL: { urls[$0] }, oscDispatch: { collector.append($0) })
        engine.setProject(project)
        engine.play()
        defer { engine.stop() }

        // Chờ qua mốc 0.5s (cue 1) và 2.5s (cue 2) + SFX đã vào.
        Thread.sleep(forTimeInterval: 3.0)

        let snapshot = engine.snapshot()
        let fired = collector.addresses
        #expect(fired.contains(folder.cues[0].address), "Cue 0.5s phải bắn: \(fired)")
        #expect(fired.contains(folder.cues[1].address), "Cue 2.5s phải bắn: \(fired)")

        if Self.audioAvailable() {
            // Music kết thúc ở 3s -> SFX (tới 3.2s) phải giữ clock, không reset.
            #expect(snapshot.seconds > 2.5, "Timecode phải tiến: \(snapshot.seconds)")
            #expect(snapshot.clockSource == "music" || snapshot.clockSource == "sfx")
        } else {
            #expect(snapshot.clockSource == "monotonic")
        }

        // 5) Waveform LOD từ file thật.
        let peaks = try WaveformStore.buildPeaks(url: musicURL)
        #expect(!peaks.isEmpty)
        #expect(peaks[0].samplesPerBucket == WaveformStore.baseSamplesPerBucket)

        // 6) Lưu / mở lại .hsc, kiểm tra toàn vẹn nội dung.
        let store = ProjectStore()
        let docDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hs-show-doc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: docDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: docDir) }
        let docURL = docDir.appendingPathComponent("show.hsc")

        var saved = engine.project()
        saved.library = [music, sfx]
        try store.save(saved, to: docURL)
        let reloaded = try store.load(from: docURL)

        #expect(reloaded.library.count == 2)
        let reloadedFolder = try #require(reloaded.activeFolder)
        #expect(reloadedFolder.audioClips.count == 2)
        #expect(reloadedFolder.placements.count == 2)
        #expect(reloadedFolder.placements.map(\.frame).sorted() == [15, 75])
        #expect(reloadedFolder.audioClips.allSatisfy { $0.type == .music || $0.type == .sfx })
        #expect(reloaded.schemaVersion == Project.currentSchemaVersion)
    }

    @Test("Seek giữa show rồi phát tiếp không bắn lại cue cũ")
    func seekMidShowDoesNotReplay() throws {
        var folder = Folder(name: "Show")
        for frame in [0, 30, 60, 90] {
            let definition = CueDefinition(name: "C\(frame)", address: "/c/\(frame)", args: [.int(1)])
            folder.cues.append(definition)
            folder.placements.append(CuePlacement(cueID: definition.id, frame: frame, laneName: "R1"))
        }
        var project = Project(songs: [folder], activeSongID: folder.id)
        project.settings.fps = .fps30

        let collector = ShowMessageCollector()
        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { collector.append($0) })
        engine.setProject(project)

        // Seek tới 2s (frame 60) -> chỉ cue 60 và 90 được phép bắn.
        engine.seek(to: 60)
        engine.play()
        Thread.sleep(forTimeInterval: 1.2)
        engine.stop()

        let fired = collector.addresses
        #expect(fired.contains("/c/60"), "Cue tại đúng playhead phải bắn: \(fired)")
        #expect(!fired.contains("/c/0"), "Không chase cue đã qua: \(fired)")
        #expect(!fired.contains("/c/30"), "Không chase cue đã qua: \(fired)")
    }
}

final class ShowMessageCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [OSCMessage] = []

    var addresses: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage.map(\.address)
    }

    func append(_ message: OSCMessage) {
        lock.lock()
        defer { lock.unlock() }
        storage.append(message)
    }
}

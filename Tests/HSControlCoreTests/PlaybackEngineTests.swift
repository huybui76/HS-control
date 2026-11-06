import Testing
import Foundation
@testable import HSControlCore

/// Test transport + boundary của PlaybackEngine (không cần audio hardware).
@Suite("Playback engine transport", .serialized)
struct PlaybackEngineTests {

    private func makeProject(
        contentSeconds: Double = 0,
        cueFrames: [Int] = [],
        endMode: PlaybackEndMode = .infinite,
        loop: Bool = false
    ) -> Project {
        var folder = Folder(name: "Bài")
        if contentSeconds > 0 {
            let lane = folder.lanes.first { $0.kind == .audio }!
            folder.audioClips = [AudioClip(
                songID: UUID(),
                laneID: lane.id,
                type: .music,
                timelineStart: 0,
                sourceStart: 0,
                sourceEnd: contentSeconds
            )]
        }
        for frame in cueFrames {
            let definition = CueDefinition(name: "C\(frame)", address: "/c/\(frame)")
            folder.cues.append(definition)
            folder.placements.append(CuePlacement(cueID: definition.id, frame: frame, laneName: "R1"))
        }
        var settings = Settings()
        settings.playbackEndMode = endMode
        settings.loop = loop
        return Project(settings: settings, songs: [folder], activeSongID: folder.id)
    }

    @Test("Play/pause/stop cập nhật snapshot")
    func transportStates() {
        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { _ in })
        engine.setProject(makeProject())

        #expect(engine.snapshot().isPlaying == false)
        engine.play()
        #expect(engine.snapshot().isPlaying)

        Thread.sleep(forTimeInterval: 0.15)
        engine.pause()
        let paused = engine.snapshot()
        #expect(!paused.isPlaying)
        #expect(paused.frame > 0)

        engine.stop()
        let stopped = engine.snapshot()
        #expect(!stopped.isPlaying)
        #expect(stopped.frame == 0)
    }

    @Test("Timecode chạy đúng khi không có audio (monotonic)")
    func monotonicAdvances() {
        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { _ in })
        engine.setProject(makeProject())
        engine.play()
        defer { engine.stop() }

        Thread.sleep(forTimeInterval: 0.5)
        let snapshot = engine.snapshot()
        #expect(snapshot.clockSource == "monotonic")
        #expect(abs(snapshot.seconds - 0.5) < 0.15, "seconds=\(snapshot.seconds)")
    }

    @Test("Seek 100 lần không drift")
    func seekNoDrift() {
        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { _ in })
        engine.setProject(makeProject())
        engine.play()
        defer { engine.stop() }

        for _ in 0..<100 {
            engine.seek(to: 900)
        }
        let snapshot = engine.snapshot()
        #expect(abs(Double(snapshot.frame) - 900) < 2, "frame=\(snapshot.frame)")
    }

    @Test("Cue bắn đúng frame khi tua và phát")
    func cueFiresOnPlayback() {
        let engine = PlaybackEngine()
        let collector = MessageCollector()
        engine.configure(songURL: { _ in nil }, oscDispatch: { message in collector.append(message) })
        engine.setProject(makeProject(cueFrames: [0, 15]))

        engine.play()
        // 15 frame @30fps = 0.5s; chờ 0.9s để cả hai cue chắc chắn bắn.
        Thread.sleep(forTimeInterval: 0.9)
        engine.stop()

        let addresses = collector.addresses
        #expect(addresses.contains("/c/0"))
        #expect(addresses.contains("/c/15"))
        // Không bắn lặp.
        #expect(addresses.filter { $0 == "/c/0" }.count == 1)
    }

    @Test("Seek qua cue không chase")
    func seekPastCueDoesNotFire() {
        let engine = PlaybackEngine()
        let collector = MessageCollector()
        engine.configure(songURL: { _ in nil }, oscDispatch: { message in collector.append(message) })
        engine.setProject(makeProject(cueFrames: [30, 60]))

        engine.seek(to: 600)
        engine.play()
        Thread.sleep(forTimeInterval: 0.2)
        engine.stop()

        #expect(collector.addresses.isEmpty, "Không được chase cue đã qua: \(collector.addresses)")
    }

    @Test("Loop quay về 0 khi vượt nội dung")
    func loopResets() {
        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { _ in })
        var project = makeProject(cueFrames: [0])
        project.settings.loop = true
        engine.setProject(project)
        // Nội dung ngắn 0.2s -> loop sau 6 frame.
        engine.play()
        Thread.sleep(forTimeInterval: 0.6)
        let snapshot = engine.snapshot()
        engine.stop()
        #expect(snapshot.isPlaying, "Loop phải tiếp tục phát")
        #expect(snapshot.frame < 40, "Đã loop về đầu, frame=\(snapshot.frame)")
    }

    @Test("contentEndPlus10 chỉ dừng khi nội dung > 180s")
    func contentEndModeThreshold() {
        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { _ in })
        let project = makeProject(contentSeconds: 60, endMode: .contentEndPlus10)
        engine.setProject(project)
        engine.play()
        defer { engine.stop() }

        Thread.sleep(forTimeInterval: 0.3)
        // Nội dung 60s <= 180s -> phải chạy vô hạn, không tự dừng.
        #expect(engine.snapshot().isPlaying)
    }

    @Test("Đổi speed không làm nhảy frame")
    func speedChangeNoJump() {
        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { _ in })
        engine.setProject(makeProject())
        engine.play()
        defer { engine.stop() }

        Thread.sleep(forTimeInterval: 0.3)
        let before = engine.snapshot().frame
        engine.setSpeed(2.0)
        let after = engine.snapshot().frame
        #expect(abs(after - before) < 3, "before=\(before) after=\(after)")
        #expect(engine.snapshot().speed == 2.0)
    }

    @Test("Đổi Bài lấy đúng playhead riêng của Bài")
    func folderSwitchKeepsOwnPlayhead() throws {
        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { _ in })

        var folderA = Folder(name: "A")
        folderA.playbackState = PlaybackState(playheadFrame: 300, isPlaying: false)
        let folderB = Folder(name: "B")
        var project = Project(songs: [folderA, folderB], activeSongID: folderA.id)
        project.settings.fps = .fps30
        engine.setProject(project)

        engine.selectFolder(id: folderA.id)
        #expect(abs(engine.snapshot().frame - 300) < 1)

        engine.selectFolder(id: folderB.id)
        #expect(engine.snapshot().frame == 0, "Bài B không được thấy playhead của Bài A")

        engine.selectFolder(id: folderA.id)
        #expect(abs(engine.snapshot().frame - 300) < 1)
    }
}

final class MessageCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [OSCMessage] = []

    var addresses: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage.map(\.address)
    }

    var messages: [OSCMessage] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        storage.removeAll(keepingCapacity: true)
    }

    func append(_ message: OSCMessage) {
        lock.lock()
        defer { lock.unlock() }
        storage.append(message)
    }
}

@Suite("Float và Piano playback rules", .serialized)
struct CueModePlaybackTests {

    private func project(mode: CueMode, frames: [Int], duration: Int = 0) -> Project {
        var folder = Folder(name: "Bài")
        for frame in frames {
            let definition = CueDefinition(
                name: "C\(frame)",
                address: "/cue/\(frame)",
                args: [.int(1)],
                mode: mode
            )
            folder.cues.append(definition)
            folder.placements.append(CuePlacement(
                cueID: definition.id,
                frame: frame,
                durationFrames: duration,
                laneName: "R1"
            ))
        }
        return Project(songs: [folder], activeSongID: folder.id)
    }

    @Test("Float KHÔNG được phát lại trong v1")
    func floatDoesNotPlayback() {
        let engine = PlaybackEngine()
        let collector = MessageCollector()
        engine.configure(songURL: { _ in nil }, oscDispatch: { message in collector.append(message) })
        engine.setProject(project(mode: .float, frames: [0, 10, 20]))

        engine.play()
        Thread.sleep(forTimeInterval: 0.6)
        engine.stop()

        #expect(collector.addresses.isEmpty, "Float không được gửi OSC: \(collector.addresses)")
    }

    @Test("Trigger phát đúng một lần")
    func triggerFiresOnce() {
        let engine = PlaybackEngine()
        let collector = MessageCollector()
        engine.configure(songURL: { _ in nil }, oscDispatch: { message in collector.append(message) })
        engine.setProject(project(mode: .trigger, frames: [0]))

        engine.play()
        Thread.sleep(forTimeInterval: 0.4)
        engine.stop()
        #expect(collector.addresses == ["/cue/0"])
    }

    @Test("Piano gửi args lúc bắt đầu và giá trị off lúc kết thúc")
    func pianoSendsOnAndOff() {
        let engine = PlaybackEngine()
        let collector = MessageCollector()
        engine.configure(songURL: { _ in nil }, oscDispatch: { message in collector.append(message) })
        // 15 frame @30fps = 0.5s
        engine.setProject(project(mode: .piano, frames: [0], duration: 15))

        engine.play()
        Thread.sleep(forTimeInterval: 0.9)
        engine.stop()

        let messages = collector.messages
        #expect(messages.count >= 2, "Phải có on và off: \(messages.count)")
        #expect(messages.first?.args == [.int(1)])
        #expect(messages.last?.args == [.int(0)], "Off phải là 0: \(messages.last?.args ?? [])")
        #expect(messages.allSatisfy { $0.address == "/cue/0" })
    }
}

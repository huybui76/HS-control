import Testing
import Foundation
@testable import HSControlCore

/// Hiệu chỉnh clock theo audio: ngưỡng mềm/cứng, không dao động, không nhảy.
///
/// Đây là hàm thuần nên kiểm chứng được tuyệt đối — không phụ thuộc audio hardware.
@Suite("Clock correction")
struct ClockCorrectionTests {

    @Test("Lệch 0 -> không hiệu chỉnh")
    func noDrift() {
        let result = ClockCorrection.apply(fallbackFrame: 100, audioFrame: 100)
        #expect(result.kind == .none)
        #expect(result.frame == 100)
    }

    @Test("Lệch dưới ngưỡng nhiễu (0.01 frame) -> không hiệu chỉnh")
    func belowNoise() {
        let result = ClockCorrection.apply(fallbackFrame: 100, audioFrame: 100.005)
        #expect(result.kind == .none)
        #expect(result.frame == 100)
    }

    @Test("Lệch nhỏ -> hiệu chỉnh MỀM, không nhảy bằng audio")
    func smallDriftSoft() {
        let audio = 101.0
        let result = ClockCorrection.apply(fallbackFrame: 100, audioFrame: audio)
        #expect(result.kind == .soft)
        // Không được nhảy thẳng tới audio (gây giật), cũng không đứng yên.
        #expect(result.frame > 100)
        #expect(result.frame < audio)
        // 2% của 1 frame.
        #expect(abs(result.frame - 100.02) < 0.0001)
    }

    @Test("Lệch đúng ngưỡng 1.5 frame -> vẫn mềm")
    func atSoftBoundary() {
        let result = ClockCorrection.apply(fallbackFrame: 100, audioFrame: 101.5)
        #expect(result.kind == .soft, "1.5 frame chưa vượt ngưỡng cứng")
    }

    @Test("Lệch lớn hơn 1.5 frame -> hard resync tuyệt đối")
    func largeDriftHard() {
        let result = ClockCorrection.apply(fallbackFrame: 100, audioFrame: 110)
        #expect(result.kind == .hard)
        #expect(result.frame == 110)
    }

    @Test("Lệch lớn phía âm -> hard resync, không kẹp sai")
    func largeNegativeDrift() {
        let result = ClockCorrection.apply(fallbackFrame: 110, audioFrame: 100)
        #expect(result.kind == .hard)
        #expect(result.frame == 100)
    }

    @Test("Hiệu chỉnh mềm hội tụ, không dao động")
    func softConverges() {
        var frame = 100.0
        let audio = 102.0
        var previousDelta = audio - frame
        for _ in 0..<200 {
            let result = ClockCorrection.apply(fallbackFrame: frame, audioFrame: audio)
            if result.kind == .hard {
                frame = result.frame
                break
            }
            frame = result.frame
            let delta = audio - frame
            // Mỗi bước phải giảm khoảng cách, không được đổi dấu.
            #expect(delta <= previousDelta + 0.0001, "delta tăng: \(previousDelta) -> \(delta)")
            #expect(delta >= 0, "vượt qua audio: \(delta)")
            previousDelta = delta
        }
        #expect(abs(audio - frame) < 0.01, "không hội tụ: \(frame)")
    }

    @Test("Giá trị NaN/infinity không làm sập")
    func nonFiniteSafe() {
        let nan = ClockCorrection.apply(fallbackFrame: .nan, audioFrame: 10)
        #expect(nan.frame == 0)
        let inf = ClockCorrection.apply(fallbackFrame: 10, audioFrame: .infinity)
        #expect(inf.kind == .none)
        #expect(inf.frame == 10)
    }

    @Test("Hằng số hiệu chỉnh giữ đúng giá trị đã chốt")
    func constantsPinned() {
        #expect(PlaybackEngine.softCorrectionFactor == 0.02)
        #expect(PlaybackEngine.hardResyncFrames == 1.5)
    }
}

/// Các đường ngắt transport phải nhả Piano — nếu không, Resolume treo clip vĩnh viễn.
@Suite("Piano release on every transport break", .serialized)
struct PianoReleaseTests {

    private func pianoProject(address: String = "/piano", duration: Int = 600) -> Project {
        var folder = Folder(name: "Bài")
        let definition = CueDefinition(
            name: "P",
            address: address,
            args: [.int(1)],
            mode: .piano
        )
        folder.cues.append(definition)
        folder.placements.append(CuePlacement(
            cueID: definition.id, frame: 0, durationFrames: duration, laneName: "R1"
        ))
        return Project(songs: [folder], activeSongID: folder.id)
    }

    private func makeEngine(_ project: Project) -> (PlaybackEngine, MessageCollector) {
        let engine = PlaybackEngine()
        let collector = MessageCollector()
        engine.configure(songURL: { _ in nil }, oscDispatch: { collector.append($0) })
        engine.setProject(project)
        return (engine, collector)
    }

    private func assertReleased(_ collector: MessageCollector, source: String) {
        let messages = collector.messages
        let onCount = messages.filter { $0.args == [.int(1)] }.count
        let offCount = messages.filter { $0.args == [.int(0)] }.count
        #expect(onCount == 1, "\(source): số lần note on = \(onCount)")
        #expect(offCount == 1, "\(source): số lần note off = \(offCount), messages=\(messages.map(\.args.displayText))")
        #expect(messages.last?.args == [.int(0)], "\(source): message cuối phải là note off")
    }

    @Test("Stop khi Piano đang mở -> nhả note")
    func stopReleases() {
        let (engine, collector) = makeEngine(pianoProject())
        engine.play()
        Thread.sleep(forTimeInterval: 0.1)
        engine.stop()
        Thread.sleep(forTimeInterval: 0.05)
        assertReleased(collector, source: "stop")
    }

    @Test("Pause khi Piano đang mở -> nhả note")
    func pauseReleases() {
        let (engine, collector) = makeEngine(pianoProject())
        engine.play()
        Thread.sleep(forTimeInterval: 0.1)
        engine.pause()
        Thread.sleep(forTimeInterval: 0.05)
        assertReleased(collector, source: "pause")
    }

    @Test("Seek khi Piano đang mở -> nhả note")
    func seekReleases() {
        let (engine, collector) = makeEngine(pianoProject())
        engine.play()
        Thread.sleep(forTimeInterval: 0.1)
        engine.seek(to: 300)
        Thread.sleep(forTimeInterval: 0.05)
        engine.stop()
        Thread.sleep(forTimeInterval: 0.05)
        // Một note on, và note off cho lần seek (lần stop không còn piano mở).
        let offs = collector.messages.filter { $0.args == [.int(0)] }
        #expect(offs.count >= 1, "seek phải nhả note: \(collector.messages.map(\.args.displayText))")
    }

    @Test("Đổi Bài khi Piano đang mở -> nhả note")
    func songSwitchReleases() {
        var project = pianoProject()
        let other = Folder(name: "Bài khác")
        project.songs.append(other)
        let (engine, collector) = makeEngine(project)
        engine.play()
        Thread.sleep(forTimeInterval: 0.1)
        engine.selectFolder(id: other.id)
        Thread.sleep(forTimeInterval: 0.05)
        engine.stop()
        Thread.sleep(forTimeInterval: 0.05)
        let offs = collector.messages.filter { $0.args == [.int(0)] }
        #expect(offs.count >= 1, "đổi Bài phải nhả note: \(collector.messages.map(\.args.displayText))")
    }

    @Test("Xoá cue Piano đang mở -> nhả note")
    func deleteReleases() {
        let project = pianoProject()
        let (engine, collector) = makeEngine(project)
        engine.play()
        Thread.sleep(forTimeInterval: 0.1)

        var folder = project.songs[0]
        folder.placements.removeAll()
        folder.cues.removeAll()
        engine.updateActiveFolder(folder)
        Thread.sleep(forTimeInterval: 0.1)
        engine.stop()
        Thread.sleep(forTimeInterval: 0.05)

        let offs = collector.messages.filter { $0.args == [.int(0)] }
        #expect(offs.count >= 1, "xoá cue phải nhả note: \(collector.messages.map(\.args.displayText))")
    }

    @Test("Piano tự hết duration vẫn nhả đúng một lần")
    func naturalRelease() {
        let (engine, collector) = makeEngine(pianoProject(duration: 6)) // 6 frame = 0.2s
        engine.play()
        Thread.sleep(forTimeInterval: 0.45)
        engine.stop()
        Thread.sleep(forTimeInterval: 0.05)

        let offs = collector.messages.filter { $0.args == [.int(0)] }
        #expect(offs.count == 1, "phải nhả đúng 1 lần: \(offs.count)")
    }

    @Test("Loop nhả Piano trước khi quay về đầu")
    func loopReleases() {
        var project = pianoProject(duration: 3)
        project.settings.loop = true
        if let lane = project.songs[0].lanes.first(where: { $0.kind == .audio }) {
            var folder = project.songs[0]
            folder.audioClips = [AudioClip(
                songID: UUID(), laneID: lane.id, type: .music,
                timelineStart: 0, sourceStart: 0, sourceEnd: 0.1
            )]
            project.songs[0] = folder
        }
        let (engine, collector) = makeEngine(project)
        engine.play()
        Thread.sleep(forTimeInterval: 0.6)
        engine.stop()
        Thread.sleep(forTimeInterval: 0.05)

        let onCount = collector.messages.filter { $0.args == [.int(1)] }.count
        let offCount = collector.messages.filter { $0.args == [.int(0)] }.count
        #expect(onCount >= 1, "phải bật lại sau loop")
        #expect(offCount >= onCount - 1,
                "số note off (\(offCount)) phải bám số note on (\(onCount))")
    }
}

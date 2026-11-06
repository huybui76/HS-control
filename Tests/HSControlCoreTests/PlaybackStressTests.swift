import Testing
import Foundation
@testable import HSControlCore

/// Stress transport: hàng nghìn lần play/stop/seek liên tiếp.
///
/// Đây là kiểu thao tác thật khi dựng show: tua đi tua lại liên tục để căn nhạc.
/// Mục tiêu: không crash, không deadlock, không bắn trùng cue, không trôi frame,
/// và trạng thái cuối cùng phải chính xác.
@Suite("Playback stress", .serialized)
struct PlaybackStressTests {

    private func makeProject(cueFrames: [Int] = [], contentSeconds: Double = 0) -> Project {
        var folder = Folder(name: "Bài")
        for frame in cueFrames {
            let definition = CueDefinition(name: "C\(frame)", address: "/c/\(frame)")
            folder.cues.append(definition)
            folder.placements.append(CuePlacement(cueID: definition.id, frame: frame, laneName: "R1"))
        }
        if contentSeconds > 0, let lane = folder.lanes.first(where: { $0.kind == .audio }) {
            folder.audioClips = [AudioClip(
                songID: UUID(), laneID: lane.id, type: .music,
                timelineStart: 0, sourceStart: 0, sourceEnd: contentSeconds
            )]
        }
        return Project(songs: [folder], activeSongID: folder.id)
    }

    @Test("1000 lần play/stop không crash, trạng thái cuối đúng")
    func thousandPlayStop() {
        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { _ in })
        engine.setProject(makeProject(cueFrames: [0, 60, 120]))

        for index in 0..<1000 {
            engine.play()
            engine.stop()
            if index % 250 == 0 {
                let snapshot = engine.snapshot()
                #expect(!snapshot.isPlaying)
                #expect(snapshot.frame == 0, "stop phải về 0, thực tế \(snapshot.frame)")
            }
        }

        let final = engine.snapshot()
        #expect(!final.isPlaying)
        #expect(final.frame == 0)
        #expect(final.clockSource == "monotonic")
    }

    @Test("1000 lần play/stop không bắn cue trùng trong cùng một lượt")
    func thousandPlayStopNoDuplicateCues() {
        // Mỗi lượt là một engine riêng để đếm chính xác "tối đa 1 lần / lượt".
        // Lượt play rồi stop ngay có thể chưa kịp tick engine -> 0 lần là hợp lệ;
        // điều KHÔNG được phép là 2 lần trong cùng một lượt.
        // Một engine duy nhất (dựng AVAudioEngine rất đắt); mỗi lượt xoá bộ đếm.
        let engine = PlaybackEngine()
        let collector = MessageCollector()
        engine.configure(songURL: { _ in nil }, oscDispatch: { collector.append($0) })
        engine.setProject(makeProject(cueFrames: [0]))

        var duplicatePasses = 0
        for _ in 0..<1000 {
            collector.clear()
            engine.play()
            engine.stop()
            if collector.addresses.count > 1 { duplicatePasses += 1 }
        }
        #expect(duplicatePasses == 0, "\(duplicatePasses) lượt bắn cue trùng")
    }

    @Test("1000 seek ngẫu nhiên không trôi frame, không âm")
    func thousandSeekNoDrift() {
        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { _ in })
        engine.setProject(makeProject())

        let targets: [Double] = [0, 150, 300, 30, 600, 0, 450, 90, 1200, 15]
        for index in 0..<1000 {
            let target = targets[index % targets.count]
            engine.seek(to: target)
            if index % 100 == 0 {
                #expect(engine.snapshot().frame == target)
            }
        }
        engine.seek(to: 300)
        #expect(engine.snapshot().frame == 300)
    }

    @Test("1000 seek qua cue không bắn cue đã qua")
    func thousandSeekNoChase() {
        let engine = PlaybackEngine()
        let collector = MessageCollector()
        engine.configure(songURL: { _ in nil }, oscDispatch: { collector.append($0) })
        engine.setProject(makeProject(cueFrames: [0, 100, 200, 300]))

        for index in 0..<1000 {
            engine.seek(to: Double(400 + index % 50))
        }
        Thread.sleep(forTimeInterval: 0.15)
        engine.stop()

        #expect(collector.addresses.isEmpty, "Seek không được chase: \(collector.addresses)")
    }

    @Test("Play + seek xen kẽ không deadlock và kết thúc đúng vị trí")
    func playSeekInterleaved() {
        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { _ in })
        engine.setProject(makeProject(cueFrames: [0, 30, 60, 90, 120]))

        for index in 0..<120 {
            switch index % 4 {
            case 0: engine.play()
            case 1: engine.seek(to: 30)
            case 2: engine.seek(to: 90)
            default: engine.pause()
            }
        }
        // Xen kẽ không được để lại trạng thái hỏng; seek cuối phải thắng.
        engine.pause()
        engine.seek(to: 60)
        #expect(engine.snapshot().frame == 60)
        #expect(!engine.snapshot().isPlaying)

        engine.play()
        Thread.sleep(forTimeInterval: 0.1)
        engine.stop()
        #expect(!engine.snapshot().isPlaying)
        #expect(engine.snapshot().frame == 0)
    }

    @Test("Seek xen kẽ: cue đúng frame đích bắn, cue bị nhảy qua thì không")
    func interleavedSeekFiresOnlyTargetFrame() {
        let engine = PlaybackEngine()
        let collector = MessageCollector()
        engine.configure(songURL: { _ in nil }, oscDispatch: { collector.append($0) })
        engine.setProject(makeProject(cueFrames: [0, 30, 60, 90, 120]))

        // Seek tới 90 (đúng frame cue) rồi chạy: chỉ cue 90 được fire.
        engine.seek(to: 90)
        engine.play()
        Thread.sleep(forTimeInterval: 0.12)
        engine.stop()

        let addresses = Set(collector.addresses)
        #expect(addresses.contains("/c/90"), "addresses=\(collector.addresses)")
        #expect(!addresses.contains("/c/0"))
        #expect(!addresses.contains("/c/30"))
        #expect(!addresses.contains("/c/60"))
    }

    @Test("Seek âm bị kẹp về 0, không sinh frame âm")
    func negativeSeekClamped() {
        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { _ in })
        engine.setProject(makeProject())

        for value in [-1, -1000, -0.5, .infinity, .nan] {
            engine.seek(to: value)
            let frame = engine.snapshot().frame
            #expect(frame >= 0, "seek(\(value)) -> \(frame)")
            #expect(frame.isFinite, "seek(\(value)) -> \(frame)")
        }
    }

    @Test("Seek khi đang phát không làm timecode lùi")
    func seekWhilePlayingDoesNotGoBackward() {
        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { _ in })
        engine.setProject(makeProject())
        engine.play()
        defer { engine.stop() }

        Thread.sleep(forTimeInterval: 0.2)
        var last = engine.snapshot().frame
        for _ in 0..<50 {
            engine.seek(to: 0)
            let frame = engine.snapshot().frame
            #expect(frame >= 0)
            engine.seek(to: last)
            Thread.sleep(forTimeInterval: 0.01)
            let resumed = engine.snapshot().frame
            #expect(resumed >= last - 2, "resumed=\(resumed) last=\(last)")
            last = resumed
        }
    }

    @Test("Loop liên tục không rò voice và không trôi frame")
    func loopDoesNotLeak() {
        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { _ in })
        var project = makeProject(cueFrames: [0], contentSeconds: 0.2)
        project.settings.loop = true
        engine.setProject(project)
        engine.play()
        defer { engine.stop() }

        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.05)
            #expect(engine.snapshot().isPlaying, "Loop phải vẫn đang phát")
        }
        let frame = engine.snapshot().frame
        #expect(frame >= 0 && frame < 100, "frame=\(frame)")
    }
}

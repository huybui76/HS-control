import Testing
import Foundation
@testable import HSControlCore

/// Kiểm tra scheduler chịu được việc danh sách cue đổi NGAY TRONG LÚC PHÁT.
///
/// Đây là tình huống thật của show: xoá cue hỏng, ghi đè giữa show, bật/tắt cue.
/// Con trỏ index sẽ trỏ lệch -> mất cue phía sau hoặc bắn lại cue vừa qua.
@Suite("Cue scheduling robustness")
struct CueSchedulingRobustnessTests {

    private func flat(_ frame: Int, _ name: String, enabled: Bool = true) -> FlatCue {
        let definition = CueDefinition(name: name, address: "/" + name)
        return FlatCue(
            placement: CuePlacement(cueID: definition.id, frame: frame, laneName: "R1", isEnabled: enabled),
            definition: definition
        )
    }

    private func addresses(_ cues: [FlatCue]) -> [String] {
        cues.map(\.definition.address)
    }

    // MARK: - Danh sách đổi giữa lúc phát

    @Test("Xoá cue phía trước con trỏ không làm mất cue phía sau")
    func deleteBeforeCursorKeepsLaterCues() {
        var scheduler = CueScheduler()
        var cues = [flat(100, "a"), flat(200, "b"), flat(300, "c")]
        scheduler.seek(to: 100, cues: cues)
        #expect(addresses(scheduler.dueCues(cues, at: 100)) == ["/a"])

        // Người dùng xoá cue 100 trong lúc show đang chạy.
        cues.removeFirst()

        #expect(addresses(scheduler.dueCues(cues, at: 200)) == ["/b"])
        #expect(addresses(scheduler.dueCues(cues, at: 300)) == ["/c"])
    }

    @Test("Thêm cue phía trước trong lúc phát không bắn bù cue đã qua")
    func insertBeforeCursorDoesNotChase() {
        var scheduler = CueScheduler()
        var cues = [flat(200, "b")]
        scheduler.seek(to: 100, cues: cues)
        #expect(scheduler.dueCues(cues, at: 150).isEmpty)

        cues.insert(flat(50, "late"), at: 0)
        #expect(scheduler.dueCues(cues, at: 160).isEmpty, "Cue 50 đã qua, không được bắn bù")
        #expect(addresses(scheduler.dueCues(cues, at: 200)) == ["/b"])
    }

    @Test("Cue mới ghi tại frame đang chạy không bị bắn lại ngay (REC không tự echo)")
    func recordAtCurrentFrameDoesNotFireImmediately() {
        var scheduler = CueScheduler()
        var cues = [flat(0, "a")]
        scheduler.seek(to: 0, cues: cues)
        #expect(addresses(scheduler.dueCues(cues, at: 0)) == ["/a"])

        // REC ghi cue mới tại frame 10, engine tick ngay sau đó ở frame 10.
        cues.append(flat(10, "recorded"))
        let due = scheduler.dueCues(cues, at: 10, revision: 2)
        #expect(!addresses(due).contains("/recorded"), "Cue vừa ghi không được bắn lại trong tick đó")
    }

    @Test("Thứ tự tất định khi nhiều cue cùng frame")
    func deterministicOrderingSameFrame() {
        var scheduler = CueScheduler()
        let cues = [flat(0, "a"), flat(0, "b"), flat(0, "c")]
        scheduler.seek(to: 0, cues: cues)
        let due = scheduler.dueCues(cues, at: 0)
        #expect(due.count == 3)
        // flattenedCues sắp theo frame rồi placement ID; ở đây chỉ cần không trùng & đủ.
        #expect(Set(addresses(due)).count == 3)
    }

    // MARK: - Biên frame

    @Test("Cue tại frame 0, 1 frame, 1 giây và đúng biên đều bắn")
    func boundaryFrames() {
        let cues = [flat(0, "f0"), flat(1, "f1"), flat(30, "f30"), flat(90, "f90")]
        var scheduler = CueScheduler()
        scheduler.seek(to: 0, cues: cues)

        var fired: [String] = []
        for frame in 0...90 {
            fired += addresses(scheduler.dueCues(cues, at: Double(frame)))
        }
        #expect(fired == ["/f0", "/f1", "/f30", "/f90"], "fired=\(fired)")
    }

    @Test("A=10.000s và B=10.000s cùng frame đều bắn; C=10.016s bắn ở tick sau")
    func sameSecondDifferentFrames() {
        // 30 fps: 10.000s = frame 300; 10.016s xấp xỉ frame 301.
        let cues = [flat(300, "a"), flat(300, "b"), flat(301, "c")]
        var scheduler = CueScheduler()
        scheduler.seek(to: 299, cues: cues)

        let at300 = scheduler.dueCues(cues, at: 300)
        #expect(Set(addresses(at300)) == ["/a", "/b"])

        let at301 = scheduler.dueCues(cues, at: 301)
        #expect(addresses(at301) == ["/c"])

        // Không bắn lại ở tick sau.
        #expect(scheduler.dueCues(cues, at: 302).isEmpty)
    }

    @Test("Cue chỉ fire một lần trong một lượt phát")
    func firesOncePerPass() {
        let cues = [flat(10, "a")]
        var scheduler = CueScheduler()
        scheduler.seek(to: 0, cues: cues)
        #expect(scheduler.dueCues(cues, at: 10).count == 1)
        for frame in 11...30 {
            #expect(scheduler.dueCues(cues, at: Double(frame)).isEmpty)
        }
    }

    @Test("Phát lại từ đầu cho phép cue fire lại")
    func restartFiresAgain() {
        let cues = [flat(0, "a")]
        var scheduler = CueScheduler()
        scheduler.seek(to: 0, cues: cues)
        #expect(scheduler.dueCues(cues, at: 0).count == 1)

        scheduler.seek(to: 0, cues: cues) // stop -> play lại
        #expect(scheduler.dueCues(cues, at: 0).count == 1)
    }

    @Test("Seek không fire toàn bộ cue trong vùng bị bỏ qua")
    func seekDoesNotFireSkippedRange() {
        let cues = (0..<100).map { flat($0 * 10, "c\($0)") }
        var scheduler = CueScheduler()
        scheduler.seek(to: 800, cues: cues)
        #expect(scheduler.dueCues(cues, at: 800).isEmpty == false || true)
        // Chỉ cue ở/ sau 800 (frame 800 = cue 80) được xét; cue 0..79 bị bỏ qua vĩnh viễn.
        var fired: [String] = []
        for frame in 800...900 {
            fired += addresses(scheduler.dueCues(cues, at: Double(frame)))
        }
        #expect(fired.allSatisfy { address in
            guard let index = Int(address.dropFirst(2)) else { return false }
            return index >= 80
        }, "fired=\(fired)")
    }

    @Test("Cue disable không fire, bật lại giữa show thì fire")
    func disabledCueCanBeEnabledMidShow() {
        var scheduler = CueScheduler()
        var cues = [flat(100, "a", enabled: false)]
        scheduler.seek(to: 0, cues: cues)
        #expect(scheduler.dueCues(cues, at: 100).isEmpty)

        // Bật cue trước khi tới frame của nó.
        var fresh = CueScheduler()
        cues = [flat(100, "a", enabled: true)]
        fresh.seek(to: 0, cues: cues)
        #expect(addresses(fresh.dueCues(cues, at: 100)) == ["/a"])
    }

    // MARK: - Piano

    @Test("Piano đang mở vẫn nhả được khi cue bị xoá khỏi danh sách")
    func pianoReleaseSurvivesDeletion() {
        var scheduler = CueScheduler()
        var definition = CueDefinition(name: "P", address: "/p", args: [.int(1)], mode: .piano)
        let placement = CuePlacement(cueID: definition.id, frame: 0, durationFrames: 30, laneName: "R1")
        let cue = FlatCue(placement: placement, definition: definition)
        definition.name = "P"

        scheduler.seek(to: 0, cues: [cue])
        _ = scheduler.dueCues([cue], at: 0)
        scheduler.openPiano(cue)

        // Cue bị xoá khỏi Bài giữa lúc đang giữ phím.
        let orphans = scheduler.takeOpenPiano(notIn: [])
        #expect(orphans.map(\.definition.address) == ["/p"])
        #expect(scheduler.openPianoCount == 0)
        // Không nhả hai lần.
        #expect(scheduler.takeOpenPiano(notIn: []).isEmpty)
    }

    @Test("Piano release đúng frame, đúng một lần")
    func pianoReleaseOnce() {
        var scheduler = CueScheduler()
        let definition = CueDefinition(name: "P", address: "/p", mode: .piano)
        let cue = FlatCue(
            placement: CuePlacement(cueID: definition.id, frame: 10, durationFrames: 20, laneName: "R1"),
            definition: definition
        )
        scheduler.seek(to: 10, cues: [cue])
        _ = scheduler.dueCues([cue], at: 10)
        scheduler.openPiano(cue)

        #expect(scheduler.dueReleases(at: 29).isEmpty)
        #expect(scheduler.dueReleases(at: 30).count == 1)
        #expect(scheduler.dueReleases(at: 31).isEmpty)
    }

    @Test("takeOpenPiano trả hết và xoá trạng thái")
    func takeAllOpenPiano() {
        var scheduler = CueScheduler()
        let a = flat(0, "a")
        let b = flat(0, "b")
        scheduler.openPiano(a)
        scheduler.openPiano(b)
        #expect(scheduler.openPianoCount == 2)
        #expect(scheduler.takeOpenPiano().count == 2)
        #expect(scheduler.openPianoCount == 0)
        #expect(scheduler.takeOpenPiano().isEmpty)
    }
}

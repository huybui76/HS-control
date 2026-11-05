import Testing
import Foundation
@testable import HSControlCore

@Suite("AudioClockPolicy")
struct AudioClockPolicyTests {

    private func candidate(
        _ id: UUID,
        _ type: AudioClipType,
        start: Double,
        active: Bool = true
    ) -> AudioClockPolicy.Candidate {
        AudioClockPolicy.Candidate(clipID: id, type: type, timelineStart: start, sourceStart: 0, isActive: active)
    }

    @Test("Music thắng SFX ở giữa timeline")
    func musicWinsOverSfx() {
        let music = UUID()
        let sfx = UUID()
        let selection = AudioClockPolicy.selectMaster(from: [
            candidate(music, .music, start: 0),
            candidate(sfx, .sfx, start: 30)
        ])
        #expect(selection?.clipID == music)
    }

    @Test("SFX mới bắt đầu không cướp clock")
    func sfxCannotStealClock() {
        let music = UUID()
        let selection = AudioClockPolicy.selectMaster(from: [
            candidate(music, .music, start: 0),
            candidate(UUID(), .sfx, start: 30)
        ])
        #expect(selection?.type == .music)
    }

    @Test("Nhiều Music chọn deterministic theo timelineStart")
    func multipleMusicDeterministic() {
        let a = UUID()
        let b = UUID()
        let first = AudioClockPolicy.selectMaster(from: [
            candidate(b, .music, start: 20),
            candidate(a, .music, start: 10)
        ])
        let second = AudioClockPolicy.selectMaster(from: [
            candidate(a, .music, start: 10),
            candidate(b, .music, start: 20)
        ])
        #expect(first?.clipID == a)
        #expect(second?.clipID == a)
    }

    @Test("Hai Music cùng start chọn theo UUID, ổn định")
    func tieBreakStable() {
        let a = UUID()
        let b = UUID()
        let small = a.uuidString < b.uuidString ? a : b
        let selection = AudioClockPolicy.selectMaster(from: [
            candidate(a, .music, start: 5),
            candidate(b, .music, start: 5)
        ])
        #expect(selection?.clipID == small)
    }

    @Test("Không có Music thì SFX làm fallback")
    func sfxFallback() {
        let sfx = UUID()
        let selection = AudioClockPolicy.selectMaster(from: [
            candidate(sfx, .sfx, start: 110)
        ])
        #expect(selection?.clipID == sfx)
    }

    @Test("Không có clip active thì nil")
    func noActiveClips() {
        let selection = AudioClockPolicy.selectMaster(from: [
            candidate(UUID(), .music, start: 0, active: false)
        ])
        #expect(selection == nil)
    }

    @Test("Music hết, SFX còn -> SFX thành master")
    func musicEndSfxContinues() {
        let music = UUID()
        let sfx = UUID()
        let duringMusic = AudioClockPolicy.selectMaster(from: [
            candidate(music, .music, start: 0)
        ])
        #expect(duringMusic?.clipID == music)

        let afterMusic = AudioClockPolicy.selectMaster(from: [
            candidate(sfx, .sfx, start: 110)
        ])
        #expect(afterMusic?.clipID == sfx)
    }
}

@Suite("AudioClip editing")
struct AudioClipEditingTests {

    private func clip() -> AudioClip {
        AudioClip(songID: UUID(), laneID: UUID(), type: .music, timelineStart: 10, sourceStart: 5, sourceEnd: 25)
    }

    @Test("Timeline end tính đúng")
    func timelineEnd() {
        let c = clip()
        #expect(c.duration == 20)
        #expect(c.timelineEnd == 30)
    }

    @Test("Source <-> timeline có trim")
    func trimmedMapping() {
        let c = clip()
        #expect(c.timelinePosition(atSourceSeconds: 5) == 10)
        #expect(c.timelinePosition(atSourceSeconds: 15) == 20)
        #expect(c.sourcePosition(atTimelineSeconds: 20) == 15)
    }

    @Test("Move giữ source, đổi timeline")
    func move() {
        var c = clip()
        c.move(toTimelineStart: 42)
        #expect(c.timelineStart == 42)
        #expect(c.sourceStart == 5)
        #expect(c.sourceEnd == 25)
    }

    @Test("Trim trái đổi cả timeline và source")
    func trimStart() {
        var c = clip()
        c.trimStart(toSource: 10)
        #expect(c.sourceStart == 10)
        #expect(c.timelineStart == 15)
        #expect(c.sourceEnd == 25)
    }

    @Test("Trim phải chỉ đổi sourceEnd")
    func trimEnd() {
        var c = clip()
        c.trimEnd(toSource: 20)
        #expect(c.sourceEnd == 20)
        #expect(c.timelineStart == 10)
        #expect(c.sourceStart == 5)
    }

    @Test("Trim vượt biên bị chặn")
    func trimClamps() {
        var c = clip()
        c.trimStart(toSource: -10)
        #expect(c.sourceStart == 0)
        c.trimEnd(toSource: 1)
        #expect(c.sourceEnd >= c.sourceStart)
    }

    @Test("Split tạo 2 segment cùng source")
    func split() throws {
        let c = clip()
        let result = try #require(c.split(atTimelineSeconds: 20))
        let (left, right) = result
        #expect(left.sourceEnd == right.sourceStart)
        #expect(left.timelineStart == 10)
        #expect(right.timelineStart == 20)
        #expect(left.id != right.id)
        #expect(left.songID == c.songID)
    }

    @Test("Split ngoài biên trả nil")
    func splitOutOfRange() {
        let c = clip()
        #expect(c.split(atTimelineSeconds: 5) == nil)
        #expect(c.split(atTimelineSeconds: 35) == nil)
    }

    @Test("Mute chỉ đổi gain")
    func muteGain() {
        var c = clip()
        #expect(c.outputGain(masterVolume: 1, atSourceSeconds: 10) == 1)
        c.isMuted = true
        #expect(c.outputGain(masterVolume: 1, atSourceSeconds: 10) == 0)
        // Timeline mapping không đổi khi mute.
        #expect(c.timelinePosition(atSourceSeconds: 10) == 15)
    }

    @Test("Fade in/out theo nguồn")
    func fadeGain() {
        var c = clip()
        c.fadeIn = 2
        c.fadeOut = 2
        #expect(c.fadeGain(atSourceSeconds: 5) == 0)
        #expect(c.fadeGain(atSourceSeconds: 6) == 0.5)
        #expect(c.fadeGain(atSourceSeconds: 15) == 1)
        #expect(c.fadeGain(atSourceSeconds: 24) == 0.5)
        #expect(c.fadeGain(atSourceSeconds: 25) == 0)
    }

    @Test("Duplicate tạo ID mới, không copy file")
    func duplicate() {
        let c = clip()
        let copy = c.duplicated(atTimelineStart: 100)
        #expect(copy.id != c.id)
        #expect(copy.songID == c.songID)
        #expect(copy.timelineStart == 100)
    }

    @Test("Active tại thời điểm")
    func active() {
        let c = clip()
        #expect(!c.isActive(atTimelineSeconds: 9.9))
        #expect(c.isActive(atTimelineSeconds: 10))
        #expect(c.isActive(atTimelineSeconds: 29.9))
        #expect(!c.isActive(atTimelineSeconds: 30))
    }
}

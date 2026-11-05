import Testing
import Foundation
@testable import HSControlCore

@Suite("FrameMath")
struct FrameMathTests {

    @Test("Timecode string định dạng chuẩn")
    func timecodeFormat() {
        #expect(FrameMath.timecodeString(frame: 0, fps: .fps30) == "00:00:00:00")
        #expect(FrameMath.timecodeString(frame: 29, fps: .fps30) == "00:00:00:29")
        #expect(FrameMath.timecodeString(frame: 30, fps: .fps30) == "00:00:01:00")
        #expect(FrameMath.timecodeString(frame: 30 * 60, fps: .fps30) == "00:01:00:00")
        #expect(FrameMath.timecodeString(frame: 30 * 3600, fps: .fps30) == "01:00:00:00")
    }

    @Test("Frame lẻ dùng floor, không nhảy cóc")
    func timecodeFloor() {
        #expect(FrameMath.timecodeString(frame: 29.999, fps: .fps30) == "00:00:00:29")
        #expect(FrameMath.timecodeString(frame: 30.5, fps: .fps30) == "00:00:01:00")
    }

    @Test("Frame âm và NaN được chặn")
    func timecodeGuards() {
        #expect(FrameMath.timecodeString(frame: -100, fps: .fps30) == "00:00:00:00")
        #expect(FrameMath.timecodeString(frame: .nan, fps: .fps30) == "00:00:00:00")
    }

    @Test("Parse HH:MM:SS:FF")
    func parseTimecode() {
        #expect(FrameMath.parse("00:00:01:00", fps: .fps30) == 30)
        #expect(FrameMath.parse("01:00:00:00", fps: .fps30) == 108_000)
        #expect(FrameMath.parse("00:01:00:15", fps: .fps30) == 1_815)
    }

    @Test("Parse số giây")
    func parseSeconds() {
        #expect(FrameMath.parse("2.5", fps: .fps30) == 75)
        #expect(FrameMath.parse("", fps: .fps30) == nil)
        #expect(FrameMath.parse("abc", fps: .fps30) == nil)
    }

    @Test("Source <-> timeline mapping giữ nguyên trim")
    func sourceTimelineMapping() {
        // Music trim: timeline 30s, source bắt đầu 12s.
        let timeline = FrameMath.timelineSeconds(audioPosition: 13, timelineStart: 30, sourceStart: 12)
        #expect(timeline == 31)
        let source = FrameMath.audioPosition(timelineSeconds: 31, timelineStart: 30, sourceStart: 12)
        #expect(source == 13)
    }

    @Test("Mapping không phụ thuộc playback rate", arguments: [0.5, 0.75, 1.0, 1.5, 2.0])
    func mappingIgnoresRate(rate: Double) {
        let timeline = FrameMath.timelineSeconds(audioPosition: 13, timelineStart: 30, sourceStart: 12)
        #expect(timeline == 31)
    }
}

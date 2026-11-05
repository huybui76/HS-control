import Testing
import Foundation
@testable import HSControlCore

@Suite("TimecodeClock")
struct TimecodeClockTests {

    @Test("Clock dừng không tiến")
    func stoppedDoesNotAdvance() {
        let time = ManualTimeSource()
        let clock = TimecodeClock(fps: .fps30, timeSource: time)
        time.advance(seconds: 10)
        #expect(clock.currentFrame() == 0)
    }

    @Test("Play tiến đúng fps")
    func playAdvances() {
        let time = ManualTimeSource()
        let clock = TimecodeClock(fps: .fps30, timeSource: time)
        clock.play()
        time.advance(seconds: 1)
        #expect(abs(clock.currentFrame() - 30) < 0.001)
        time.advance(seconds: 59)
        #expect(abs(clock.currentFrame() - 1800) < 0.001)
    }

    @Test("Speed nhân đúng, không nhảy frame khi đổi")
    func speedScaling() {
        let time = ManualTimeSource()
        let clock = TimecodeClock(fps: .fps30, timeSource: time)
        clock.play()
        time.advance(seconds: 1)
        clock.setSpeed(2.0)
        // Không nhảy frame tại thời điểm đổi.
        #expect(abs(clock.currentFrame() - 30) < 0.001)
        time.advance(seconds: 1)
        #expect(abs(clock.currentFrame() - 90) < 0.001)
    }

    @Test("Speed 0.5 tiến chậm đúng")
    func speedHalf() {
        let time = ManualTimeSource()
        let clock = TimecodeClock(fps: .fps30, timeSource: time)
        clock.setSpeed(0.5)
        clock.play()
        time.advance(seconds: 2)
        #expect(abs(clock.currentFrame() - 30) < 0.001)
    }

    @Test("Pause giữ frame, resume không nhảy")
    func pauseResume() {
        let time = ManualTimeSource()
        let clock = TimecodeClock(fps: .fps30, timeSource: time)
        clock.play()
        time.advance(seconds: 1)
        clock.pause()
        let paused = clock.currentFrame()
        time.advance(seconds: 5)
        #expect(clock.currentFrame() == paused)
        clock.play()
        time.advance(seconds: 1)
        #expect(abs(clock.currentFrame() - (paused + 30)) < 0.001)
    }

    @Test("Seek 100 lần không drift")
    func seekNoDrift() {
        let time = ManualTimeSource()
        let clock = TimecodeClock(fps: .fps30, timeSource: time)
        clock.play()
        for _ in 0..<100 {
            clock.seek(to: 600)
            time.advance(seconds: 0.001)
        }
        clock.seek(to: 600)
        #expect(abs(clock.currentFrame() - 600) < 0.001)
    }

    @Test("Seek khi đang play tiếp tục đúng từ frame mới")
    func seekWhilePlaying() {
        let time = ManualTimeSource()
        let clock = TimecodeClock(fps: .fps30, timeSource: time)
        clock.play()
        clock.seek(to: 900)
        time.advance(seconds: 1)
        #expect(abs(clock.currentFrame() - 930) < 0.001)
    }

    @Test("Đổi FPS giữ nguyên giây")
    func fpsChangeKeepsSeconds() {
        let time = ManualTimeSource()
        let clock = TimecodeClock(fps: .fps30, timeSource: time)
        clock.play()
        time.advance(seconds: 2) // 60 frame @30 = 2s
        clock.setFPS(.fps60)
        #expect(abs(clock.currentFrame() - 120) < 0.001)
    }

    @Test("30 phút lệch <= 1 frame")
    func thirtyMinuteDrift() {
        let time = ManualTimeSource()
        let clock = TimecodeClock(fps: .fps30, timeSource: time)
        clock.play()
        // Mô phỏng 30 phút bằng 1800 bước 1 giây.
        for _ in 0..<1800 {
            time.advance(seconds: 1)
        }
        let expected = 1800.0 * 30
        #expect(abs(clock.currentFrame() - expected) < 1)
    }

    @Test("30 phút với tick lẻ 10ms vẫn <= 1 frame")
    func thirtyMinuteDriftTenMillisecondTicks() {
        let time = ManualTimeSource()
        let clock = TimecodeClock(fps: .fps30, timeSource: time)
        clock.play()
        let ticks = 1800 * 100
        for _ in 0..<ticks {
            time.advance(seconds: 0.01)
        }
        let expected = 1800.0 * 30
        #expect(abs(clock.currentFrame() - expected) < 1)
    }

    @Test("Speed không hợp lệ bị chặn")
    func invalidSpeed() {
        let time = ManualTimeSource()
        let clock = TimecodeClock(fps: .fps30, timeSource: time)
        clock.setSpeed(0)
        #expect(clock.speed == 1)
        clock.setSpeed(-3)
        #expect(clock.speed == 1)
    }

    @Test("Stop đưa về frame 0")
    func stopResets() {
        let time = ManualTimeSource()
        let clock = TimecodeClock(fps: .fps30, timeSource: time)
        clock.play()
        time.advance(seconds: 3)
        clock.stop()
        #expect(clock.currentFrame() == 0)
        #expect(!clock.isPlaying)
    }
}

import Testing
import Foundation
@testable import HSControlCore

@Suite("MIDI classification")
struct MIDIClassifierTests {

    @Test("Nhả nhanh < 500ms -> Trigger")
    func fastReleaseIsTrigger() {
        let result = MIDIClassifier.classify(elapsedSeconds: 0.2, durationFrames: 6, override: .auto)
        #expect(result.mode == .trigger)
        #expect(result.durationFrames == 0)
    }

    @Test("Giữ >= 500ms -> Piano")
    func slowReleaseIsPiano() {
        let result = MIDIClassifier.classify(elapsedSeconds: 0.5, durationFrames: 15, override: .auto)
        #expect(result.mode == .piano)
        #expect(result.durationFrames == 15)
    }

    @Test("Đúng biên 0.5s là Piano")
    func boundaryIsPiano() {
        #expect(MIDIClassifier.classify(elapsedSeconds: 0.499, durationFrames: 10, override: .auto).mode == .trigger)
        #expect(MIDIClassifier.classify(elapsedSeconds: 0.500, durationFrames: 15, override: .auto).mode == .piano)
    }

    @Test("Override trigger luôn trigger")
    func overrideTrigger() {
        let result = MIDIClassifier.classify(elapsedSeconds: 5, durationFrames: 150, override: .trigger)
        #expect(result.mode == .trigger)
        #expect(result.durationFrames == 0)
    }

    @Test("Override piano luôn piano")
    func overridePiano() {
        let result = MIDIClassifier.classify(elapsedSeconds: 0.01, durationFrames: 0, override: .piano)
        #expect(result.mode == .piano)
    }

    @Test("Elapsed từ nanosecond monotonic")
    func elapsedFromNanos() {
        #expect(MIDIClassifier.elapsedSeconds(startNanos: 1_000_000_000, endNanos: 1_500_000_000) == 0.5)
        // Đồng hồ lùi -> 0, không âm.
        #expect(MIDIClassifier.elapsedSeconds(startNanos: 2_000, endNanos: 1_000) == 0)
    }

    @Test("Duration âm bị chặn")
    func negativeDuration() {
        let result = MIDIClassifier.classify(elapsedSeconds: 1.0, durationFrames: -50, override: .piano)
        #expect(result.durationFrames == 0)
    }
}

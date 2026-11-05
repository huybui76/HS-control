import Foundation
import HSControlCore

/// Quy tắc phân loại một lần nhấn MIDI thành Trigger hay Piano.
///
/// Note On -> lưu thời điểm. Note Off:
///   < 500 ms  -> Trigger
///   >= 500 ms -> Piano (duration tính theo frame)
/// Ngưỡng 500 ms là hành vi của bản Electron và được giữ nguyên.
public enum MIDIClassifier {

    public static let pianoThresholdSeconds: Double = 0.500

    public struct Result: Sendable, Equatable {
        public var mode: CueMode
        public var durationFrames: Int
        public var elapsedSeconds: Double

        public init(mode: CueMode, durationFrames: Int, elapsedSeconds: Double) {
            self.mode = mode
            self.durationFrames = durationFrames
            self.elapsedSeconds = elapsedSeconds
        }
    }

    /// `elapsedSeconds` tính từ timestamp monotonic của CoreMIDI, không phải Date().
    public static func classify(
        elapsedSeconds: Double,
        durationFrames: Int,
        override: Recorder.NoteMode
    ) -> Result {
        let clampedElapsed = max(0, elapsedSeconds)
        let clampedFrames = max(0, durationFrames)
        switch override {
        case .trigger:
            return Result(mode: .trigger, durationFrames: 0, elapsedSeconds: clampedElapsed)
        case .piano:
            return Result(mode: .piano, durationFrames: clampedFrames, elapsedSeconds: clampedElapsed)
        case .auto:
            let isPiano = clampedElapsed >= pianoThresholdSeconds
            return Result(
                mode: isPiano ? .piano : .trigger,
                durationFrames: isPiano ? clampedFrames : 0,
                elapsedSeconds: clampedElapsed
            )
        }
    }

    /// `elapsed` từ hai mốc monotonic (nanoseconds). Xử lý cả trường hợp đồng hồ lùi.
    public static func elapsedSeconds(startNanos: UInt64, endNanos: UInt64) -> Double {
        guard endNanos >= startNanos else { return 0 }
        return Double(endNanos - startNanos) / 1_000_000_000
    }
}

import Foundation
import AVFoundation

/// Thông tin file audio đọc bằng AVAudioFile — không decode toàn bộ.
public struct AudioProbe: Sendable, Equatable {
    public var duration: Double
    public var sampleRate: Double
    public var channelCount: Int
    public var fileSize: Int64

    public init(duration: Double, sampleRate: Double, channelCount: Int, fileSize: Int64) {
        self.duration = duration
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.fileSize = fileSize
    }

    /// Đọc metadata ở background. Không nạp sample vào RAM.
    public static func probe(url: URL) throws -> AudioProbe {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let sampleRate = format.sampleRate
        let duration = sampleRate > 0 ? Double(file.length) / sampleRate : 0
        // `attributesOfItem` trả Any; ép Int64 có thể thất bại nên vẫn cần ?? 0.
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        return AudioProbe(
            duration: duration,
            sampleRate: sampleRate,
            channelCount: Int(format.channelCount),
            fileSize: size
        )
    }
}

import Testing
import Foundation
import AVFoundation
@testable import HSControlCore

@Suite("Waveform LOD")
struct WaveformTests {

    @Test("Downsample dùng min/max, không average")
    func downsampleMinMax() {
        let buckets = [
            PeakBucket(min: -0.5, max: 0.2),
            PeakBucket(min: -0.1, max: 0.9),
            PeakBucket(min: -0.8, max: 0.3),
            PeakBucket(min: -0.2, max: 0.4)
        ] + Array(repeating: PeakBucket(min: 0, max: 0), count: 4)

        let result = WaveformStore.downsample(buckets)
        #expect(result.count == 1)
        #expect(result[0].min == -0.8)
        #expect(result[0].max == 0.9)
    }

    @Test("Downsample chia nhóm 8")
    func downsampleGroups() {
        var buckets: [PeakBucket] = []
        for index in 0..<16 {
            buckets.append(PeakBucket(min: Float(-index), max: Float(index)))
        }
        let result = WaveformStore.downsample(buckets)
        #expect(result.count == 2)
        #expect(result[0].min == -7)
        #expect(result[0].max == 7)
        #expect(result[1].min == -15)
        #expect(result[1].max == 15)
    }

    @Test("Pyramid dừng khi <= 60 bucket")
    func pyramidStops() throws {
        // 12800 sample -> 100 bucket base; sau 1 lần downsample còn 13 <= 60.
        let url = try makeWAV(frames: 12_800)
        defer { try? FileManager.default.removeItem(at: url) }

        let levels = try WaveformStore.buildPeaks(url: url)
        #expect(!levels.isEmpty)
        #expect(levels[0].samplesPerBucket == WaveformStore.baseSamplesPerBucket)
        #expect(levels.last!.buckets.count <= WaveformStore.stopBucketCount)
        // Mỗi level sau gấp 8 lần level trước.
        for index in 1..<levels.count {
            #expect(levels[index].samplesPerBucket == levels[index - 1].samplesPerBucket * WaveformStore.levelFactor)
        }
    }

    @Test("Pyramid 1 level khi file ngắn")
    func shortFileSingleLevel() throws {
        let url = try makeWAV(frames: 128 * 10)
        defer { try? FileManager.default.removeItem(at: url) }
        let levels = try WaveformStore.buildPeaks(url: url)
        #expect(levels.count == 1)
        #expect(levels[0].buckets.count == 10)
    }

    @Test("Peak giữ đúng min/max của sample")
    func peakValues() throws {
        let url = try makeWAVWithValues()
        defer { try? FileManager.default.removeItem(at: url) }
        let levels = try WaveformStore.buildPeaks(url: url)
        let first = try #require(levels.first?.buckets.first)
        #expect(first.min <= -0.9)
        #expect(first.max >= 0.9)
    }

    @Test("Encode/decode cache round-trip")
    func cacheRoundTrip() {
        let levels = [
            PeakLevel(samplesPerBucket: 128, buckets: [
                PeakBucket(min: -0.5, max: 0.5),
                PeakBucket(min: -1, max: 1)
            ]),
            PeakLevel(samplesPerBucket: 1024, buckets: [PeakBucket(min: -1, max: 1)])
        ]
        let data = WaveformStore.encode(levels)
        let decoded = WaveformStore.decode(data)
        #expect(decoded == levels)
    }

    @Test("Decode dữ liệu hỏng trả nil")
    func cacheCorruption() {
        #expect(WaveformStore.decode(Data()) == nil)
        #expect(WaveformStore.decode(Data("XXXX".utf8) + Data(repeating: 0, count: 20)) == nil)
    }

    @Test("Chọn LOD theo samplesPerPixel")
    func levelSelection() {
        let levels = [
            PeakLevel(samplesPerBucket: 128, buckets: []),
            PeakLevel(samplesPerBucket: 1024, buckets: []),
            PeakLevel(samplesPerBucket: 8192, buckets: [])
        ]
        #expect(WaveformStore.level(for: levels, samplesPerPixel: 100)?.samplesPerBucket == 128)
        #expect(WaveformStore.level(for: levels, samplesPerPixel: 2000)?.samplesPerBucket == 1024)
        #expect(WaveformStore.level(for: levels, samplesPerPixel: 100_000)?.samplesPerBucket == 8192)
        #expect(WaveformStore.level(for: [], samplesPerPixel: 10) == nil)
    }

    // MARK: - Fixtures

    private func makeWAV(frames: Int, sampleRate: Double = 48_000) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("hscontrol-wave-\(UUID().uuidString).wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        try autoreleasepool {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true
            ])
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
            buffer.frameLength = AVAudioFrameCount(frames)
            for index in 0..<frames {
                buffer.floatChannelData![0][index] = Float(sin(Double(index) * 0.01) * 0.5)
            }
            try file.write(from: buffer)
        }
        return url
    }

    private func makeWAVWithValues() throws -> URL {
        let frames = 256
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("hscontrol-wave-\(UUID().uuidString).wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        try autoreleasepool {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true
            ])
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
            buffer.frameLength = AVAudioFrameCount(frames)
            let samples = buffer.floatChannelData![0]
            for index in 0..<frames {
                // Xen kẽ +1 và -1 để min/max cực đại.
                samples[index] = index % 2 == 0 ? 0.99 : -0.99
            }
            try file.write(from: buffer)
        }
        return url
    }
}

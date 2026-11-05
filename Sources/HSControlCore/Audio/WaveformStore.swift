import Foundation
import AVFoundation
import os

/// Một bucket waveform: min/max (KHÔNG dùng average — average làm mất đỉnh).
public struct PeakBucket: Sendable, Equatable {
    public var min: Float
    public var max: Float

    public init(min: Float, max: Float) {
        self.min = min
        self.max = max
    }
}

/// Một mức LOD.
public struct PeakLevel: Sendable, Equatable {
    /// Số sample nguồn gộp vào một bucket.
    public var samplesPerBucket: Int
    public var buckets: [PeakBucket]

    public init(samplesPerBucket: Int, buckets: [PeakBucket]) {
        self.samplesPerBucket = samplesPerBucket
        self.buckets = buckets
    }
}

/// Pyramid waveform.
///
/// Base bucket 128 sample; mỗi level gộp 8 bucket của level dưới; dừng khi <= 60 bucket.
/// Cache nhị phân tại ~/Library/Caches/com.hs.control/peaks/<songID>.bin.
public final class WaveformStore: @unchecked Sendable {

    public static let baseSamplesPerBucket = 128
    public static let levelFactor = 8
    public static let stopBucketCount = 60

    private let lock = NSLock()
    private var cache: [UUID: [PeakLevel]] = [:]
    private var inFlight: Set<UUID> = []

    public init() {}

    public func cachedLevels(songID: UUID) -> [PeakLevel]? {
        lock.lock()
        defer { lock.unlock() }
        return cache[songID]
    }

    public func isGenerating(songID: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return inFlight.contains(songID)
    }

    /// Sinh waveform ở background. `completion` gọi trên main queue.
    public func generate(
        songID: UUID,
        url: URL,
        completion: (@Sendable ([PeakLevel]) -> Void)? = nil
    ) {
        lock.lock()
        if cache[songID] != nil || inFlight.contains(songID) {
            let existing = cache[songID]
            lock.unlock()
            if let existing, let completion {
                DispatchQueue.main.async { completion(existing) }
            }
            return
        }
        inFlight.insert(songID)
        lock.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }

            let levels: [PeakLevel]
            if let cached = Self.readCache(songID: songID) {
                levels = cached
            } else {
                do {
                    levels = try Self.buildPeaks(url: url)
                    Self.writeCache(levels, songID: songID)
                } catch {
                    levels = []
                }
            }

            self.lock.lock()
            self.cache[songID] = levels
            self.inFlight.remove(songID)
            self.lock.unlock()

            if let completion {
                DispatchQueue.main.async { completion(levels) }
            }
        }
    }

    /// Dùng cho test và cho importer đã có URL.
    public static func buildPeaks(url: URL) throws -> [PeakLevel] {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let totalFrames = AVAudioFrameCount(min(file.length, Int64(48_000 * 60 * 30)))
        guard totalFrames > 0 else { return [] }

        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames) else { return [] }
        try file.read(into: buffer)
        guard let channels = buffer.floatChannelData else { return [] }

        let frameCount = Int(buffer.frameLength)
        let channelCount = Int(format.channelCount)
        var base: [PeakBucket] = []
        base.reserveCapacity(frameCount / baseSamplesPerBucket + 1)

        var index = 0
        while index < frameCount {
            let end = min(index + baseSamplesPerBucket, frameCount)
            var minimum: Float = 0
            var maximum: Float = 0
            var first = true
            for channel in 0..<channelCount {
                let samples = channels[channel]
                for sampleIndex in index..<end {
                    let value = samples[sampleIndex]
                    if first {
                        minimum = value
                        maximum = value
                        first = false
                    } else {
                        if value < minimum { minimum = value }
                        if value > maximum { maximum = value }
                    }
                }
            }
            base.append(PeakBucket(min: minimum, max: maximum))
            index = end
        }

        var levels = [PeakLevel(samplesPerBucket: baseSamplesPerBucket, buckets: base)]
        while let last = levels.last, last.buckets.count > stopBucketCount {
            levels.append(PeakLevel(
                samplesPerBucket: last.samplesPerBucket * levelFactor,
                buckets: downsample(last.buckets)
            ))
        }
        return levels
    }

    /// Gộp `levelFactor` bucket thành một: min của min, max của max.
    public static func downsample(_ buckets: [PeakBucket]) -> [PeakBucket] {
        guard !buckets.isEmpty else { return [] }
        var result: [PeakBucket] = []
        result.reserveCapacity(buckets.count / levelFactor + 1)
        var index = 0
        while index < buckets.count {
            let end = min(index + levelFactor, buckets.count)
            var minimum = buckets[index].min
            var maximum = buckets[index].max
            for sub in (index + 1)..<end {
                minimum = Swift.min(minimum, buckets[sub].min)
                maximum = Swift.max(maximum, buckets[sub].max)
            }
            result.append(PeakBucket(min: minimum, max: maximum))
            index = end
        }
        return result
    }

    /// Chọn level phù hợp với số pixel mỗi giây và độ dài clip.
    public static func level(for levels: [PeakLevel], samplesPerPixel: Double) -> PeakLevel? {
        guard !levels.isEmpty else { return nil }
        var best = levels[0]
        for level in levels {
            if Double(level.samplesPerBucket) <= samplesPerPixel {
                best = level
            } else {
                break
            }
        }
        return best
    }

    // MARK: - Cache nhị phân

    private static func cacheURL(songID: UUID) -> URL {
        AppPaths.peakCacheDirectory.appendingPathComponent("\(songID.uuidString).bin")
    }

    /// Format: magic "HSPK", version, levelCount, rồi từng level (samplesPerBucket, bucketCount, min/max...).
    public static func encode(_ levels: [PeakLevel]) -> Data {
        var data = Data("HSPK".utf8)
        var version = UInt32(1).littleEndian
        withUnsafeBytes(of: &version) { data.append(contentsOf: $0) }
        var levelCount = UInt32(levels.count).littleEndian
        withUnsafeBytes(of: &levelCount) { data.append(contentsOf: $0) }

        for level in levels {
            var perBucket = UInt32(level.samplesPerBucket).littleEndian
            withUnsafeBytes(of: &perBucket) { data.append(contentsOf: $0) }
            var bucketCount = UInt32(level.buckets.count).littleEndian
            withUnsafeBytes(of: &bucketCount) { data.append(contentsOf: $0) }
            for bucket in level.buckets {
                var minBits = bucket.min.bitPattern.littleEndian
                var maxBits = bucket.max.bitPattern.littleEndian
                withUnsafeBytes(of: &minBits) { data.append(contentsOf: $0) }
                withUnsafeBytes(of: &maxBits) { data.append(contentsOf: $0) }
            }
        }
        return data
    }

    public static func decode(_ data: Data) -> [PeakLevel]? {
        guard data.count >= 12, data.prefix(4) == Data("HSPK".utf8) else { return nil }
        var offset = 12
        var levels: [PeakLevel] = []

        func readUInt32() -> UInt32? {
            guard offset + 4 <= data.count else { return nil }
            let value = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
            offset += 4
            return UInt32(littleEndian: value)
        }

        while offset < data.count {
            guard let perBucket = readUInt32(), let bucketCount = readUInt32() else { return nil }
            var buckets: [PeakBucket] = []
            buckets.reserveCapacity(Int(bucketCount))
            for _ in 0..<bucketCount {
                guard offset + 8 <= data.count else { return nil }
                let minBits = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
                offset += 4
                let maxBits = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
                offset += 4
                buckets.append(PeakBucket(
                    min: Float(bitPattern: UInt32(littleEndian: minBits)),
                    max: Float(bitPattern: UInt32(littleEndian: maxBits))
                ))
            }
            levels.append(PeakLevel(samplesPerBucket: Int(perBucket), buckets: buckets))
        }
        return levels
    }

    private static func readCache(songID: UUID) -> [PeakLevel]? {
        guard let data = try? Data(contentsOf: cacheURL(songID: songID)) else { return nil }
        return decode(data)
    }

    private static func writeCache(_ levels: [PeakLevel], songID: UUID) {
        AppPaths.ensureDirectories()
        let data = encode(levels)
        try? data.write(to: cacheURL(songID: songID), options: .atomic)
    }
}

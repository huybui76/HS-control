import Testing
import Foundation
import AVFoundation
@testable import HSControlCore

/// Chạy ffmpeg thật. Nếu máy không có ffmpeg thì test tự bỏ qua (không fail).
@Suite("Converter runner", .serialized)
struct ConverterRunnerTests {

    private func makeWAV(seconds: Double = 1.0) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("hs-conv-\(UUID().uuidString).wav")
        let sampleRate = 48_000.0
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        try autoreleasepool {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true
            ])
            let frames = AVAudioFrameCount(seconds * sampleRate)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            buffer.frameLength = frames
            for index in 0..<Int(frames) {
                let value = Float(sin(Double(index) * 0.02) * 0.2)
                buffer.floatChannelData![0][index] = value
                buffer.floatChannelData![1][index] = value
            }
            try file.write(from: buffer)
        }
        return url
    }

    @Test("Chuyển 2 file WAV -> mp3, có progress và output đúng")
    func convertsFiles() async throws {
        guard Converter.locateBinary(named: "ffmpeg") != nil else { return }

        let outputDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hs-conv-out-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outputDir) }

        let first = try makeWAV(seconds: 0.6)
        let second = try makeWAV(seconds: 0.5)
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }

        let settings = Converter.Settings(
            format: .mp3,
            sampleRate: 44_100,
            channels: 2,
            bitrateKbps: 192,
            outputDirectory: outputDir,
            preserveStructure: false
        )
        let runner = ConverterRunner(maxConcurrent: 2, settings: settings)
        let tracker = ProgressTracker()

        await runner.run(
            items: [first, second],
            onProgress: { url, progress in tracker.record(url: url, progress: progress) },
            onFinish: { url, error in tracker.finish(url: url, error: error) }
        )

        #expect(tracker.errors.isEmpty, "Lỗi: \(tracker.errors)")
        #expect(tracker.finishedCount == 2)

        let outputs = try FileManager.default.contentsOfDirectory(atPath: outputDir.path)
        let mp3s = outputs.filter { $0.hasSuffix(".mp3") }
        #expect(mp3s.count == 2, "outputs=\(outputs)")
        for name in mp3s {
            let path = outputDir.appendingPathComponent(name)
            let size = (try? FileManager.default.attributesOfItem(atPath: path.path)[.size] as? Int64) ?? 0
            #expect((size ?? 0) > 0, "File rỗng: \(name)")
            // ffprobe phải đọc được file kết quả.
            #expect(Converter.probeDuration(url: path) != nil)
        }
    }

    @Test("Cancel trước khi job kịp chạy vẫn báo cancelled cho mọi item")
    func cancelBeforeStartReportsAll() async throws {
        guard Converter.locateBinary(named: "ffmpeg") != nil else { return }

        let outputDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hs-conv-cancel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outputDir) }

        let source = try makeWAV(seconds: 1.0)
        defer { try? FileManager.default.removeItem(at: source) }

        let settings = Converter.Settings(
            format: .flac,
            sampleRate: 48_000,
            channels: 2,
            bitrateKbps: 320,
            outputDirectory: outputDir,
            preserveStructure: false
        )
        let runner = ConverterRunner(maxConcurrent: 1, settings: settings)
        let tracker = ProgressTracker()

        // Cancel NGAY: không item nào kịp khởi động. UI vẫn phải nhận callback cho
        // từng item, nếu không nút Convert sẽ treo ở "đang chuyển" mãi mãi.
        await runner.cancelAll()
        await runner.run(
            items: [source, source, source],
            onProgress: { _, _ in },
            onFinish: { url, error in tracker.finish(url: url, error: error) }
        )

        #expect(tracker.finishCount == 3, "finishCount=\(tracker.finishCount)")
        #expect(tracker.errors.allSatisfy { $0 == "cancelled" }, "errors=\(tracker.errors)")
    }

    @Test("Cancel dừng job đang chạy")
    func cancelStops() async throws {
        guard Converter.locateBinary(named: "ffmpeg") != nil else { return }

        let outputDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hs-conv-out-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outputDir) }

        // File dài để job vẫn đang chạy khi cancel được gọi.
        let source = try makeWAV(seconds: 20.0)
        defer { try? FileManager.default.removeItem(at: source) }

        let settings = Converter.Settings(
            format: .flac,
            sampleRate: 48_000,
            channels: 2,
            bitrateKbps: 320,
            outputDirectory: outputDir,
            preserveStructure: false
        )
        let runner = ConverterRunner(maxConcurrent: 1, settings: settings)
        let tracker = ProgressTracker()

        let task = Task {
            await runner.run(
                items: [source],
                onProgress: { _, _ in },
                onFinish: { url, error in tracker.finish(url: url, error: error) }
            )
        }
        try? await Task.sleep(for: .milliseconds(80))
        await runner.cancelAll()
        await task.value

        // Bất biến cần kiểm: cancel KHÔNG được làm mất callback (UI sẽ treo), và
        // không bao giờ báo "xong" cho một file không tồn tại trên đĩa.
        #expect(tracker.finishCount == 1, "mỗi item phải có đúng một onFinish: \(tracker.finishCount)")

        let outputs = (try? FileManager.default.contentsOfDirectory(atPath: outputDir.path)) ?? []
        let flacFiles = outputs.filter { $0.hasSuffix(".flac") }
        if tracker.errors.isEmpty {
            // Báo thành công thì file phải thật sự có (máy chuyển xong trước khi cancel).
            #expect(flacFiles.count == 1, "báo thành công nhưng outputs=\(outputs)")
        } else {
            // Báo lỗi thì phải là cancel (hoặc ffmpeg đã bị kill), không phải im lặng.
            #expect(tracker.errors.contains("cancelled"), "errors=\(tracker.errors)")
        }
    }
}

final class ProgressTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var errorsStorage: [String] = []
    private var finished = 0
    private var progressValues: [Double] = []

    var errors: [String] {
        lock.lock()
        defer { lock.unlock() }
        return errorsStorage
    }

    /// Tổng số lần onFinish được gọi (kể cả lỗi và cancelled).
    var finishCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return finished + errorsStorage.count
    }

    var finishedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return finished
    }

    var progresses: [Double] {
        lock.lock()
        defer { lock.unlock() }
        return progressValues
    }

    func record(url: URL, progress: Double) {
        lock.lock()
        defer { lock.unlock() }
        progressValues.append(progress)
    }

    func finish(url: URL, error: String?) {
        lock.lock()
        defer { lock.unlock() }
        if let error { errorsStorage.append(error) } else { finished += 1 }
    }
}

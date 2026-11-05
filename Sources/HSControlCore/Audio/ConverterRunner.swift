import Foundation
import os

/// Chạy nhiều job ffmpeg, tối đa 2 đồng thời, có pause/resume/cancel và progress.
///
/// Dùng Process + đọc stderr để lấy `time=` và tính phần trăm.
/// Không block main thread: chạy trên actor riêng.
public actor ConverterRunner {

    private struct Job {
        var url: URL
        var process: Process?
        var duration: Double
        var cancelled = false
        var paused = false
    }

    private let maxConcurrent: Int
    private let settings: Converter.Settings
    private var jobs: [URL: Job] = [:]
    private var paused = false
    private var cancelledAll = false

    public init(maxConcurrent: Int = 2, settings: Converter.Settings) {
        self.maxConcurrent = max(1, maxConcurrent)
        self.settings = settings
    }

    public func pause() {
        paused = true
    }

    public func resume() {
        paused = false
    }

    public func cancelAll() {
        cancelledAll = true
        for (_, job) in jobs {
            job.process?.terminate()
        }
    }

    /// Chạy toàn bộ. Giới hạn đồng thời bằng nhóm Task.
    public func run(
        items: [URL],
        onProgress: @escaping @Sendable (URL, Double) -> Void,
        onFinish: @escaping @Sendable (URL, String?) -> Void
    ) async {
        guard let ffmpeg = Converter.locateBinary(named: "ffmpeg") else {
            for url in items { onFinish(url, "ffmpeg not found") }
            return
        }

        try? FileManager.default.createDirectory(at: settings.outputDirectory, withIntermediateDirectories: true)

        await withTaskGroup(of: Void.self) { group in
            var iterator = items.makeIterator()
            var running = 0

            func startNext() {
                guard !cancelledAll, let url = iterator.next() else { return }
                running += 1
                group.addTask { [weak self] in
                    guard let self else { return }
                    let error = await self.runOne(
                        url: url,
                        ffmpeg: ffmpeg,
                        onProgress: onProgress
                    )
                    onFinish(url, error)
                }
            }

            for _ in 0..<maxConcurrent { startNext() }
            while await group.next() != nil {
                running -= 1
                startNext()
            }
            _ = running
        }
    }

    private func runOne(
        url: URL,
        ffmpeg: URL,
        onProgress: @escaping @Sendable (URL, Double) -> Void
    ) async -> String? {
        // Chờ nếu đang pause.
        while paused && !cancelledAll {
            try? await Task.sleep(for: .milliseconds(100))
        }
        if cancelledAll { return "cancelled" }

        let output = Converter.outputURL(for: url, settings: settings)
        try? FileManager.default.createDirectory(
            at: output.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let duration = Converter.probeDuration(url: url) ?? 0

        let process = Process()
        process.executableURL = ffmpeg
        process.arguments = Converter.arguments(input: url, output: output, settings: settings)
        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = Pipe()

        var job = Job(url: url, process: process, duration: duration)
        jobs[url] = job
        defer { jobs.removeValue(forKey: url) }

        do {
            try process.run()
        } catch {
            return "spawn failed: \(error.localizedDescription)"
        }

        // Đọc stderr theo dòng để bám tiến độ.
        let handle = stderrPipe.fileHandleForReading
        do {
            for try await line in handle.bytes.lines {
                if cancelledAll {
                    process.terminate()
                    break
                }
                // ffmpeg in "time=00:00:12.34"
                if duration > 0, let range = line.range(of: "time=") {
                    let tail = line[range.upperBound...]
                    let token = tail.split(separator: " ").first.map(String.init) ?? ""
                    if let seconds = Self.parseFFmpegTime(token) {
                        let progress = min(max(seconds / duration, 0), 1)
                        onProgress(url, progress)
                    }
                }
            }
        } catch {
            // Pipe đóng giữa chừng (process bị terminate) — không phải lỗi chuyển đổi.
        }

        process.waitUntilExit()
        job.process = nil
        jobs[url] = job

        if cancelledAll { return "cancelled" }
        if process.terminationStatus != 0 {
            return "ffmpeg exit \(process.terminationStatus)"
        }
        onProgress(url, 1)
        return nil
    }

    static func parseFFmpegTime(_ text: String) -> Double? {
        let parts = text.split(separator: ":")
        guard parts.count == 3,
              let hours = Double(parts[0]),
              let minutes = Double(parts[1]),
              let seconds = Double(parts[2]) else { return nil }
        return hours * 3600 + minutes * 60 + seconds
    }
}

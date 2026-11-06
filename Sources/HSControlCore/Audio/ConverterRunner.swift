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

        // Mỗi item phải nhận ĐÚNG MỘT onFinish, kể cả khi cancel/terminate/lỗi spawn.
        // `reported` chống gọi hai lần; sau các lô thì quét lại phần chưa báo.
        let reported = ReportedBox()

        // Chạy theo lô `maxConcurrent`: đơn giản, không cần giữ slot thủ công,
        // và vẫn đảm bảo không bao giờ vượt số job song song đã cấu hình.
        var index = 0
        while index < items.count {
            if cancelledAll {
                for position in index..<items.count {
                    reported.report(position) { onFinish(items[$0], "cancelled") }
                }
                break
            }
            let end = min(index + maxConcurrent, items.count)
            await withTaskGroup(of: Void.self) { group in
                for position in index..<end {
                    let url = items[position]
                    group.addTask { [weak self] in
                        guard let self else {
                            reported.report(position) { onFinish(items[$0], "cancelled") }
                            return
                        }
                        let error = await self.runOne(
                            url: url,
                            ffmpeg: ffmpeg,
                            onProgress: onProgress
                        )
                        reported.report(position) { onFinish(items[$0], error) }
                    }
                }
                await group.waitForAll()
            }
            index = end
            }

        // Chốt an toàn: không item nào được rời `run` mà không có callback.
        for position in items.indices where !reported.contains(position) {
            reported.report(position) { onFinish(items[$0], cancelledAll ? "cancelled" : "không chạy") }
        }
    }

    /// Đánh dấu item đã có callback, đảm bảo gọi đúng một lần.
    ///
    /// Khoá theo VỊ TRÍ trong danh sách, không theo URL: cùng một file có thể được
    /// xếp vào danh sách hai lần và mỗi lần phải có callback riêng.
    private final class ReportedBox: @unchecked Sendable {
        private let lock = NSLock()
        private var reported: Set<Int> = []

        @discardableResult
        func report(_ position: Int, _ body: (Int) -> Void) -> Bool {
            lock.lock()
            let isNew = reported.insert(position).inserted
            lock.unlock()
            if isNew { body(position) }
            return isNew
        }

        func contains(_ position: Int) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return reported.contains(position)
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

        // stderr phải được ĐỌC LIÊN TỤC, nếu không ffmpeg chặn khi pipe đầy (64 KB).
        // stdout không dùng -> /dev/null để không bao giờ bị chặn.
        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = FileHandle.nullDevice

        jobs[url] = Job(url: url, process: process, duration: duration)
        defer { jobs.removeValue(forKey: url) }

        guard (try? process.run()) != nil else {
            return "spawn failed"
        }

        // Đọc stderr trên thread riêng. `bytes.lines` không bị huỷ khi process bị terminate,
        // nên KHÔNG await nó: chỉ dùng để cập nhật tiến độ, còn việc chờ kết thúc do
        // `terminationHandler` + semaphore đảm nhiệm (luôn xảy ra, kể cả khi bị kill).
        let progressTask = Task.detached(priority: .utility) {
            let handle = stderrPipe.fileHandleForReading
            do {
                for try await line in handle.bytes.lines {
                    guard duration > 0, let range = line.range(of: "time=") else { continue }
                    let tail = line[range.upperBound...]
                    let token = tail.split(separator: " ").first.map(String.init) ?? ""
                    if let seconds = Self.parseFFmpegTime(token) {
                        onProgress(url, min(max(seconds / duration, 0), 1))
                    }
                }
            } catch {
                // Pipe đóng giữa chừng do process bị kill — bình thường.
            }
        }

        // Chờ process kết thúc trên thread nền.
        //
        // KHÔNG dùng `terminationHandler`: gán nó sau `run()` sẽ hụt callback nếu process
        // đã thoát trước đó (ffmpeg chuyển file ngắn rất nhanh) -> job treo vĩnh viễn.
        // `waitUntilExit()` luôn trả về, kể cả khi process bị `terminate()`.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .utility).async {
                process.waitUntilExit()
                continuation.resume()
            }
        }
        progressTask.cancel()
        // Đóng đầu đọc để vòng `lines` kết thúc nếu còn treo.
        try? stderrPipe.fileHandleForReading.close()

        let status = process.terminationStatus
        if cancelledAll { return "cancelled" }
        if status != 0 { return "ffmpeg exit \(status)" }
        if !FileManager.default.fileExists(atPath: output.path) {
            return "output missing"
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


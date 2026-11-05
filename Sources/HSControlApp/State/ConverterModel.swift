import Foundation
import HSControlCore
import Observation

/// Trạng thái của công cụ chuyển nhạc bằng ffmpeg.
@MainActor
@Observable
final class ConverterModel {

    struct FileItem: Identifiable {
        let id = UUID()
        var sourceURL: URL
        var displayName: String
        var state: State = .pending
        var progress: Double = 0
        var errorMessage: String?

        enum State: String {
            case pending, running, finished, failed, cancelled
        }
    }

    var items: [FileItem] = []
    var outputFormat: Converter.OutputFormat = .wav
    var sampleRate: Int = 48_000
    var channels: Int = 2
    var bitrateKbps: Int = 320
    var outputDirectory: URL?
    var preserveStructure = true
    var isRunning = false
    var isPaused = false
    var statusMessage = ""

    private var runner: ConverterRunner?
    private var queue: [UUID] = []

    // MARK: - Hàng đợi

    func addFiles(_ urls: [URL]) {
        for url in urls {
            items.append(FileItem(sourceURL: url, displayName: url.lastPathComponent))
        }
    }

    func removeItem(_ id: UUID) {
        items.removeAll { $0.id == id }
    }

    func clearFinished() {
        items.removeAll { $0.state == .finished || $0.state == .cancelled }
    }

    /// Bắt đầu chạy. Giới hạn 2 job đồng thời theo spec.
    func start() {
        guard !isRunning else { return }
        guard let outputDirectory else {
            statusMessage = Loc.t("convert.noOutput")
            return
        }
        guard Converter.locateBinary(named: "ffmpeg") != nil else {
            statusMessage = Loc.t("convert.noFFmpeg")
            return
        }
        guard Converter.locateBinary(named: "ffprobe") != nil else {
            statusMessage = Loc.t("convert.noFFprobe")
            return
        }

        isRunning = true
        isPaused = false
        queue = items.filter { $0.state == .pending }.map(\.id)

        let settings = Converter.Settings(
            format: outputFormat,
            sampleRate: sampleRate,
            channels: channels,
            bitrateKbps: bitrateKbps,
            outputDirectory: outputDirectory,
            preserveStructure: preserveStructure
        )
        let runner = ConverterRunner(maxConcurrent: 2, settings: settings)
        self.runner = runner

        Task { @MainActor in
            await runner.run(
                items: queue.compactMap { id in
                    items.first { $0.id == id }?.sourceURL
                },
                onProgress: { [weak self] url, progress in
                    Task { @MainActor in self?.applyProgress(url: url, progress: progress) }
                },
                onFinish: { [weak self] url, error in
                    Task { @MainActor in self?.applyFinish(url: url, error: error) }
                }
            )
            self.isRunning = false
            self.isPaused = false
            self.statusMessage = Loc.t("convert.done")
        }
    }

    func pause() {
        guard isRunning else { return }
        isPaused = true
        let runner = self.runner
        Task { await runner?.pause() }
    }

    func resume() {
        guard isRunning else { return }
        isPaused = false
        let runner = self.runner
        Task { await runner?.resume() }
    }

    func cancel() {
        let runner = self.runner
        Task { await runner?.cancelAll() }
        isRunning = false
        isPaused = false
        for index in items.indices where items[index].state == .running {
            items[index].state = .cancelled
        }
        statusMessage = Loc.t("convert.cancelled")
    }

    private func applyProgress(url: URL, progress: Double) {
        guard let index = items.firstIndex(where: { $0.sourceURL == url }) else { return }
        items[index].state = .running
        items[index].progress = progress
    }

    private func applyFinish(url: URL, error: String?) {
        guard let index = items.firstIndex(where: { $0.sourceURL == url }) else { return }
        if let error {
            items[index].state = .failed
            items[index].errorMessage = error
        } else {
            items[index].state = .finished
            items[index].progress = 1
        }
    }
}

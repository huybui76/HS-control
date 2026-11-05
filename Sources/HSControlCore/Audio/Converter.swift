import Foundation

/// Wrapper ffmpeg/ffprobe. Không có ffmpeg thì báo rõ, không crash.
public enum Converter {

    public enum OutputFormat: String, CaseIterable, Sendable {
        case wav, mp3, flac, m4a, ogg, aiff, opus

        public var fileExtension: String {
            switch self {
            case .aiff: return "aiff"
            default: return rawValue
            }
        }

        public var label: String { rawValue.uppercased() }

        /// Có cần bitrate không (chỉ lossy).
        public var usesBitrate: Bool {
            switch self {
            case .mp3, .m4a, .ogg, .opus: return true
            case .wav, .flac, .aiff: return false
            }
        }
    }

    public struct Settings: Sendable {
        public var format: OutputFormat
        public var sampleRate: Int
        public var channels: Int
        public var bitrateKbps: Int
        public var outputDirectory: URL
        public var preserveStructure: Bool

        public init(
            format: OutputFormat,
            sampleRate: Int,
            channels: Int,
            bitrateKbps: Int,
            outputDirectory: URL,
            preserveStructure: Bool
        ) {
            self.format = format
            self.sampleRate = sampleRate
            self.channels = channels
            self.bitrateKbps = bitrateKbps
            self.outputDirectory = outputDirectory
            self.preserveStructure = preserveStructure
        }
    }

    /// Định dạng đầu vào được hỗ trợ (chỉ để lọc trong file picker).
    public static let inputExtensions: Set<String> = [
        "mp3", "wav", "flac", "m4a", "aac", "aiff", "aif", "ogg", "oga", "opus", "wma", "alac"
    ]

    /// Tìm binary theo thứ tự: PATH, Homebrew Apple Silicon, Homebrew Intel, /usr/bin.
    public static func locateBinary(named name: String) -> URL? {
        var candidates: [String] = []
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            candidates.append(contentsOf: path.split(separator: ":").map { "\($0)/\(name)" })
        }
        candidates.append("/opt/homebrew/bin/\(name)")
        candidates.append("/usr/local/bin/\(name)")
        candidates.append("/usr/bin/\(name)")

        for candidate in candidates {
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }
        return nil
    }

    /// Lấy duration bằng ffprobe (giây).
    public static func probeDuration(url: URL) -> Double? {
        guard let ffprobe = locateBinary(named: "ffprobe") else { return nil }
        let process = Process()
        process.executableURL = ffprobe
        process.arguments = [
            "-v", "error",
            "-show_entries", "format=duration",
            "-of", "default=noprint_wrappers=1:nokey=1",
            url.path
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return Double(text)
        } catch {
            return nil
        }
    }

    /// Cấu hình output: đuôi file, codec và tham số chất lượng.
    public static func outputURL(for source: URL, settings: Settings) -> URL {
        let name = source.deletingPathExtension().lastPathComponent
        let directory: URL
        if settings.preserveStructure {
            let parentName = source.deletingLastPathComponent().lastPathComponent
            directory = settings.outputDirectory.appendingPathComponent(parentName, isDirectory: true)
        } else {
            directory = settings.outputDirectory
        }
        return directory.appendingPathComponent(name).appendingPathExtension(settings.format.fileExtension)
    }

    /// Tham số ffmpeg. Không dùng shell, không nội suy chuỗi lạ.
    public static func arguments(input: URL, output: URL, settings: Settings) -> [String] {
        var args = ["-hide_banner", "-nostdin", "-y", "-i", input.path]

        if settings.format.usesBitrate {
            args += ["-b:a", "\(settings.bitrateKbps)k"]
        }
        if settings.sampleRate > 0 {
            args += ["-ar", String(settings.sampleRate)]
        }
        if settings.channels > 0 {
            args += ["-ac", String(settings.channels)]
        }

        switch settings.format {
        case .mp3: args += ["-codec:a", "libmp3lame"]
        case .m4a: args += ["-codec:a", "aac"]
        case .ogg: args += ["-codec:a", "libvorbis"]
        case .opus: args += ["-codec:a", "libopus"]
        case .flac: args += ["-codec:a", "flac"]
        case .wav: args += ["-codec:a", "pcm_s24le"]
        case .aiff: args += ["-codec:a", "pcm_s24be"]
        }

        args.append(output.path)
        return args
    }
}

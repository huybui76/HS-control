import Testing
import Foundation
@testable import HSControlCore

@Suite("Converter")
struct ConverterTests {

    @Test("Tìm ffmpeg theo PATH và Homebrew")
    func locateBinaries() {
        // Máy dev có ffmpeg; nếu không, test này chỉ kiểm tra logic trả nil an toàn.
        if let ffmpeg = Converter.locateBinary(named: "ffmpeg") {
            #expect(FileManager.default.isExecutableFile(atPath: ffmpeg.path))
            let allowed = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
            let inKnownPath = allowed.contains { ffmpeg.path.hasPrefix($0) }
                || (ProcessInfo.processInfo.environment["PATH"] ?? "").contains(ffmpeg.deletingLastPathComponent().path)
            #expect(inKnownPath, "ffmpeg phải nằm trong PATH hoặc thư mục chuẩn: \(ffmpeg.path)")
        }
        #expect(Converter.locateBinary(named: "definitely-not-a-real-binary-xyz") == nil)
    }

    @Test("Output URL giữ cấu trúc thư mục")
    func outputPath() {
        let settings = Converter.Settings(
            format: .wav,
            sampleRate: 48_000,
            channels: 2,
            bitrateKbps: 320,
            outputDirectory: URL(fileURLWithPath: "/tmp/out"),
            preserveStructure: true
        )
        let source = URL(fileURLWithPath: "/music/show1/track.mp3")
        let output = Converter.outputURL(for: source, settings: settings)
        #expect(output.lastPathComponent == "track.wav")
        #expect(output.deletingLastPathComponent().lastPathComponent == "show1")
    }

    @Test("Output URL không giữ cấu trúc")
    func outputFlat() {
        var settings = Converter.Settings(
            format: .mp3,
            sampleRate: 44_100,
            channels: 2,
            bitrateKbps: 192,
            outputDirectory: URL(fileURLWithPath: "/tmp/out"),
            preserveStructure: true
        )
        settings.preserveStructure = false
        let output = Converter.outputURL(
            for: URL(fileURLWithPath: "/music/a/b/track.flac"),
            settings: settings
        )
        #expect(output.deletingLastPathComponent().path == "/tmp/out")
        #expect(output.lastPathComponent == "track.mp3")
    }

    @Test("Tham số ffmpeg có codec + sample rate + channels")
    func arguments() {
        let settings = Converter.Settings(
            format: .mp3,
            sampleRate: 48_000,
            channels: 2,
            bitrateKbps: 320,
            outputDirectory: URL(fileURLWithPath: "/tmp/out"),
            preserveStructure: false
        )
        let args = Converter.arguments(
            input: URL(fileURLWithPath: "/in.wav"),
            output: URL(fileURLWithPath: "/out.mp3"),
            settings: settings
        )
        #expect(args.contains("libmp3lame"))
        #expect(args.contains("48000"))
        #expect(args.contains("320k"))
        #expect(args.last == "/out.mp3")
        #expect(!args.contains("-i/-o"))
    }

    @Test("Định dạng lossless không có bitrate")
    func losslessNoBitrate() {
        let settings = Converter.Settings(
            format: .flac,
            sampleRate: 96_000,
            channels: 1,
            bitrateKbps: 320,
            outputDirectory: URL(fileURLWithPath: "/tmp"),
            preserveStructure: false
        )
        let args = Converter.arguments(
            input: URL(fileURLWithPath: "/a.wav"),
            output: URL(fileURLWithPath: "/a.flac"),
            settings: settings
        )
        #expect(!args.contains("-b:a"))
        #expect(args.contains("flac"))
    }

    @Test("Parse time= của ffmpeg")
    func parseTime() {
        #expect(ConverterRunner.parseFFmpegTime("00:00:12.34") == 12.34)
        #expect(ConverterRunner.parseFFmpegTime("01:02:03.00") == 3723)
        #expect(ConverterRunner.parseFFmpegTime("garbage") == nil)
        #expect(ConverterRunner.parseFFmpegTime("12.5") == nil)
    }

    @Test("Đuôi file đúng cho từng định dạng")
    func extensions() {
        #expect(Converter.OutputFormat.wav.fileExtension == "wav")
        #expect(Converter.OutputFormat.aiff.fileExtension == "aiff")
        #expect(Converter.OutputFormat.opus.fileExtension == "opus")
        #expect(Converter.OutputFormat.mp3.fileExtension == "mp3")
    }
}

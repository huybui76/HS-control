import Foundation

/// Cấu hình toàn project. Không chứa state runtime.
public struct Settings: Codable, Equatable, Sendable {
    public var fps: FPS
    public var listenPort: UInt16
    public var targets: [OSCTarget]
    public var recFilter: RecFilterPreset
    public var recFilterRegex: String
    public var masterVolume: Double
    public var midiTemplate: String
    public var playbackEndMode: PlaybackEndMode
    public var loop: Bool
    /// Cờ SMPTE Input. V1 KHÔNG decode LTC — chỉ lưu và hiển thị.
    public var smpteInput: Bool

    public init(
        fps: FPS = .default,
        listenPort: UInt16 = 7000,
        targets: [OSCTarget] = [],
        recFilter: RecFilterPreset = .connect,
        recFilterRegex: String = "",
        masterVolume: Double = 0.9,
        midiTemplate: String = "/midi/note/{n}",
        playbackEndMode: PlaybackEndMode = .infinite,
        loop: Bool = false,
        smpteInput: Bool = false
    ) {
        self.fps = fps
        self.listenPort = listenPort
        self.targets = targets
        self.recFilter = recFilter
        self.recFilterRegex = recFilterRegex
        self.masterVolume = masterVolume
        self.midiTemplate = midiTemplate
        self.playbackEndMode = playbackEndMode
        self.loop = loop
        self.smpteInput = smpteInput
    }

    // Decode chịu lỗi: file cũ/thiếu field vẫn mở được thay vì ném lỗi toàn bộ project.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        fps = (try? c.decode(FPS.self, forKey: .fps)) ?? d.fps
        listenPort = (try? c.decode(UInt16.self, forKey: .listenPort)) ?? d.listenPort
        targets = (try? c.decode([OSCTarget].self, forKey: .targets)) ?? d.targets
        recFilter = (try? c.decode(RecFilterPreset.self, forKey: .recFilter)) ?? d.recFilter
        recFilterRegex = (try? c.decode(String.self, forKey: .recFilterRegex)) ?? d.recFilterRegex
        masterVolume = (try? c.decode(Double.self, forKey: .masterVolume)) ?? d.masterVolume
        midiTemplate = (try? c.decode(String.self, forKey: .midiTemplate)) ?? d.midiTemplate
        playbackEndMode = (try? c.decode(PlaybackEndMode.self, forKey: .playbackEndMode)) ?? d.playbackEndMode
        loop = (try? c.decode(Bool.self, forKey: .loop)) ?? d.loop
        smpteInput = (try? c.decode(Bool.self, forKey: .smpteInput)) ?? d.smpteInput
    }
}

/// Cách kết thúc phát.
public enum PlaybackEndMode: String, Codable, CaseIterable, Sendable {
    /// Chạy vô hạn.
    case infinite
    /// Dừng ở cuối nội dung + 10s, nhưng chỉ khi nội dung > 180s.
    case contentEndPlus10

    public var label: String {
        switch self {
        case .infinite: return "Chạy vô hạn"
        case .contentEndPlus10: return "Hết nội dung + 10s"
        }
    }
}

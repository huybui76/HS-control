import Foundation

/// Trạng thái playback RIÊNG của từng Bài. Không rò sang Bài khác.
public struct PlaybackState: Codable, Equatable, Sendable {
    public var playheadFrame: Double
    public var isPlaying: Bool
    public var speed: Double
    public var viewStartSeconds: Double
    public var pixelsPerSecond: Double
    public var verticalScroll: Double

    public init(
        playheadFrame: Double = 0,
        isPlaying: Bool = false,
        speed: Double = 1,
        viewStartSeconds: Double = 0,
        pixelsPerSecond: Double = 0,
        verticalScroll: Double = 0
    ) {
        self.playheadFrame = playheadFrame
        self.isPlaying = isPlaying
        self.speed = speed
        self.viewStartSeconds = viewStartSeconds
        self.pixelsPerSecond = pixelsPerSecond
        self.verticalScroll = verticalScroll
    }
}

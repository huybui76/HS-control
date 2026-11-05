import Foundation

public enum AudioClipType: String, Codable, CaseIterable, Sendable {
    case music
    case sfx

    public var label: String {
        switch self {
        case .music: return "Music"
        case .sfx: return "SFX"
        }
    }
}

public enum LaneKind: String, Codable, CaseIterable, Sendable {
    case video
    case audio
    case record

    public var shortLabel: String {
        switch self {
        case .video: return "V"
        case .audio: return "A"
        case .record: return "R"
        }
    }
}

public struct Lane: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: LaneKind
    public var isLocked: Bool

    public init(id: UUID = UUID(), name: String, kind: LaneKind, isLocked: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isLocked = isLocked
    }
}

/// Instance audio trên timeline. KHÔNG có bản sao file vật lý.
///
/// Mọi mốc thời gian là GIÂY trong timeline. `offsetFrames` và `mainAudioSongID` không tồn tại.
public struct AudioClip: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var songID: UUID
    public var laneID: UUID
    public var type: AudioClipType

    /// Vị trí bắt đầu trên timeline (giây).
    public var timelineStart: Double
    /// Điểm bắt đầu trong file nguồn (giây).
    public var sourceStart: Double
    /// Điểm kết thúc trong file nguồn (giây).
    public var sourceEnd: Double

    public var volume: Double
    public var fadeIn: Double
    public var fadeOut: Double
    public var isMuted: Bool

    public init(
        id: UUID = UUID(),
        songID: UUID,
        laneID: UUID,
        type: AudioClipType = .music,
        timelineStart: Double = 0,
        sourceStart: Double = 0,
        sourceEnd: Double = 0,
        volume: Double = 1,
        fadeIn: Double = 0,
        fadeOut: Double = 0,
        isMuted: Bool = false
    ) {
        self.id = id
        self.songID = songID
        self.laneID = laneID
        self.type = type
        self.timelineStart = timelineStart
        self.sourceStart = sourceStart
        self.sourceEnd = sourceEnd
        self.volume = volume
        self.fadeIn = fadeIn
        self.fadeOut = fadeOut
        self.isMuted = isMuted
    }

    /// Độ dài phát trên timeline.
    public var duration: Double {
        max(0, sourceEnd - sourceStart)
    }

    public var timelineEnd: Double {
        timelineStart + duration
    }

    public func isActive(atTimelineSeconds t: Double) -> Bool {
        t >= timelineStart && t < timelineEnd
    }

    /// Vị trí trong file nguồn ứng với thời điểm timeline.
    public func sourcePosition(atTimelineSeconds t: Double) -> Double {
        sourceStart + (t - timelineStart)
    }

    /// Vị trí timeline ứng với một sample trong file nguồn.
    public func timelinePosition(atSourceSeconds s: Double) -> Double {
        timelineStart + (s - sourceStart)
    }

    /// Gain do fade in/out. Fade KHÔNG ảnh hưởng timecode.
    public func fadeGain(atSourceSeconds s: Double) -> Double {
        let local = s - sourceStart
        let length = duration
        guard length > 0 else { return 1 }
        var gain = 1.0
        if fadeIn > 0, local < fadeIn {
            gain *= max(0, local / fadeIn)
        }
        let fromEnd = sourceEnd - s
        if fadeOut > 0, fromEnd < fadeOut {
            gain *= max(0, fromEnd / fadeOut)
        }
        return min(max(gain, 0), 1)
    }

    /// Gain đầu ra cuối cùng. Mute chỉ đổi gain — không làm mất clock source.
    public func outputGain(masterVolume: Double, atSourceSeconds s: Double) -> Double {
        guard !isMuted else { return 0 }
        return min(max(masterVolume * volume * fadeGain(atSourceSeconds: s), 0), 1)
    }

    // MARK: - Biên tập

    /// Move trên timeline, giữ nguyên source.
    public mutating func move(toTimelineStart newStart: Double) {
        timelineStart = max(0, newStart)
    }

    /// Trim mép trái: đổi cả timelineStart và sourceStart một lượng bằng nhau.
    public mutating func trimStart(toSource newSourceStart: Double) {
        let clamped = min(max(0, newSourceStart), sourceEnd)
        let delta = clamped - sourceStart
        sourceStart = clamped
        timelineStart = max(0, timelineStart + delta)
    }

    /// Trim mép phải: chỉ đổi sourceEnd.
    public mutating func trimEnd(toSource newSourceEnd: Double) {
        sourceEnd = max(sourceStart, newSourceEnd)
    }

    /// Cắt tại thời điểm timeline thành hai segment CÙNG source.
    /// Trả về clip thứ hai (bên phải). Không tạo file mới.
    public func split(atTimelineSeconds t: Double) -> (AudioClip, AudioClip)? {
        guard t > timelineStart + 0.0001, t < timelineEnd - 0.0001 else { return nil }
        let sourceSplit = sourcePosition(atTimelineSeconds: t)
        var left = self
        var right = self
        left.sourceEnd = sourceSplit
        right.id = UUID()
        right.sourceStart = sourceSplit
        right.timelineStart = t
        return (left, right)
    }

    /// Nhân bản instance (copy/paste) — cùng songID, ID mới.
    public func duplicated(atTimelineStart newStart: Double) -> AudioClip {
        var copy = self
        copy.id = UUID()
        copy.timelineStart = max(0, newStart)
        return copy
    }
}

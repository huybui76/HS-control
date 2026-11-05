import Foundation

/// Một Bài — đơn vị độc lập của show.
///
/// Mỗi Bài có cue/placement/lane/audio clip/rec state RIÊNG.
/// Tuyệt đối không có state ẩn dùng chung giữa các Bài.
/// KHÔNG có `offsetFrames` (đã bị loại bỏ hoàn toàn).
public struct Folder: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var color: String

    public var isHidden: Bool
    public var isCollapsed: Bool

    public var cues: [CueDefinition]
    public var placements: [CuePlacement]

    public var lanes: [Lane]
    public var audioClips: [AudioClip]

    /// Lane R nhận cue khi REC.
    public var recLaneID: UUID?

    public var playbackState: PlaybackState?

    public init(
        id: UUID = UUID(),
        name: String,
        color: String = "#ff8a00",
        isHidden: Bool = false,
        isCollapsed: Bool = false,
        cues: [CueDefinition] = [],
        placements: [CuePlacement] = [],
        lanes: [Lane] = Folder.defaultLanes(),
        audioClips: [AudioClip] = [],
        recLaneID: UUID? = nil,
        playbackState: PlaybackState? = nil
    ) {
        self.id = id
        self.name = name
        self.color = color
        self.isHidden = isHidden
        self.isCollapsed = isCollapsed
        self.cues = cues
        self.placements = placements
        self.lanes = lanes
        self.audioClips = audioClips
        self.recLaneID = recLaneID
        self.playbackState = playbackState
    }

    // Decode chịu lỗi để file thiếu field vẫn mở được.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? "Bài"
        color = (try? c.decode(String.self, forKey: .color)) ?? "#ff8a00"
        isHidden = (try? c.decode(Bool.self, forKey: .isHidden)) ?? false
        isCollapsed = (try? c.decode(Bool.self, forKey: .isCollapsed)) ?? false
        cues = (try? c.decode([CueDefinition].self, forKey: .cues)) ?? []
        placements = (try? c.decode([CuePlacement].self, forKey: .placements)) ?? []
        lanes = (try? c.decode([Lane].self, forKey: .lanes)) ?? Folder.defaultLanes()
        audioClips = (try? c.decode([AudioClip].self, forKey: .audioClips)) ?? []
        recLaneID = try? c.decodeIfPresent(UUID.self, forKey: .recLaneID)
        playbackState = try? c.decodeIfPresent(PlaybackState.self, forKey: .playbackState)
    }

    public static func defaultLanes() -> [Lane] {
        [
            Lane(name: "V1", kind: .video),
            Lane(name: "V2", kind: .video),
            Lane(name: "A1", kind: .audio),
            Lane(name: "A2", kind: .audio),
            Lane(name: "R1", kind: .record),
            Lane(name: "R2", kind: .record)
        ]
    }

    // MARK: - Truy vấn

    public func cue(withID cueID: UUID) -> CueDefinition? {
        cues.first { $0.id == cueID }
    }

    public func lane(named name: String) -> Lane? {
        lanes.first { $0.name == name }
    }

    public func lane(withID id: UUID) -> Lane? {
        lanes.first { $0.id == id }
    }

    /// Cue đã làm phẳng, sắp theo frame. Chỉ của Bài này.
    public func flattenedCues() -> [FlatCue] {
        let lookup = Dictionary(cues.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return placements.compactMap { placement in
            guard let definition = lookup[placement.cueID] else { return nil }
            return FlatCue(placement: placement, definition: definition)
        }
        .sorted { lhs, rhs in
            if lhs.placement.frame != rhs.placement.frame { return lhs.placement.frame < rhs.placement.frame }
            return lhs.placement.id.uuidString < rhs.placement.id.uuidString
        }
    }

    /// Điểm cuối nội dung (giây): audio xa nhất và cue xa nhất.
    public func contentEndSeconds(fps: FPS) -> Double {
        var endFrames = 0.0
        for clip in audioClips {
            endFrames = max(endFrames, clip.timelineEnd * fps.value)
        }
        for cue in flattenedCues() {
            endFrames = max(endFrames, Double(cue.placement.endFrame))
        }
        return endFrames / fps.value
    }

    public var allAudioClips: [AudioClip] { audioClips }

    public func audioClips(onLane laneID: UUID) -> [AudioClip] {
        audioClips.filter { $0.laneID == laneID }
    }
}

/// Cue đã làm phẳng để scheduler dùng.
public struct FlatCue: Identifiable, Equatable, Sendable {
    public var placement: CuePlacement
    public var definition: CueDefinition

    public var id: UUID { placement.id }

    public init(placement: CuePlacement, definition: CueDefinition) {
        self.placement = placement
        self.definition = definition
    }
}

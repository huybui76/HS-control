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

    // MARK: - Quản lý lane

    /// Cue tham chiếu lane bằng TÊN, audio clip bằng ID. Xoá lane phải dọn cả hai.

    /// Có thể xoá lane này không: luôn phải còn ít nhất một lane cùng loại,
    /// nếu không Bài sẽ mất chỗ chứa cue (V/R) hoặc chỗ đặt audio (A).
    public func canRemoveLane(id: UUID) -> Bool {
        guard let lane = lane(withID: id) else { return false }
        let sameKind = lanes.filter { $0.kind == lane.kind }
        return sameKind.count > 1
    }

    /// Số cue đang nằm trên lane (theo tên lane).
    public func cueCount(onLaneID id: UUID) -> Int {
        guard let lane = lane(withID: id) else { return 0 }
        return placements.filter { $0.laneName == lane.name }.count
    }

    /// Số clip audio đang nằm trên lane (theo ID lane).
    public func clipCount(onLaneID id: UUID) -> Int {
        audioClips.filter { $0.laneID == id }.count
    }

    /// Thêm lane mới cùng loại, đặt ngay sau lane cuối của loại đó.
    /// Trả về lane vừa tạo, hoặc nil nếu không hợp lệ.
    @discardableResult
    public mutating func addLane(kind: LaneKind) -> Lane? {
        let sameKind = lanes.filter { $0.kind == kind }
        let nextIndex = sameKind.count + 1
        let name = "\(kind.shortLabel)\(nextIndex)"
        // Tránh trùng tên nếu user đã xoá lane giữa chừng rồi thêm lại.
        var candidate = name
        var suffix = nextIndex
        while lanes.contains(where: { $0.name == candidate }) {
            suffix += 1
            candidate = "\(kind.shortLabel)\(suffix)"
        }
        let lane = Lane(name: candidate, kind: kind)

        // Chèn sau lane cuối cùng của cùng loại, để thứ tự V/A/R được giữ.
        if let lastIndex = lanes.lastIndex(where: { $0.kind == kind }) {
            lanes.insert(lane, at: lastIndex + 1)
        } else {
            lanes.append(lane)
        }
        return lane
    }

    /// Xoá lane và toàn bộ dữ liệu NẰM TRÊN LANE ĐÓ (chỉ trong timeline).
    ///
    /// Không xoá file nhạc, không xoá Song trong Library. Cue definition chỉ bị xoá
    /// khi không còn placement nào khác trỏ tới.
    /// Trả về false nếu vi phạm quy tắc "phải còn lane cùng loại".
    @discardableResult
    public mutating func removeLane(id: UUID) -> Bool {
        guard let lane = lane(withID: id), canRemoveLane(id: id) else { return false }

        // 1) Cue trên lane: xoá placement theo tên lane.
        let removedPlacementCueIDs = Set(
            placements.filter { $0.laneName == lane.name }.map(\.cueID)
        )
        placements.removeAll { $0.laneName == lane.name }

        // 2) Xoá definition mồ côi (không còn placement nào trỏ tới).
        let remainingCueIDs = Set(placements.map(\.cueID))
        cues.removeAll { removedPlacementCueIDs.contains($0.id) && !remainingCueIDs.contains($0.id) }

        // 3) Clip audio trên lane: xoá instance, KHÔNG xoá Song.
        audioClips.removeAll { $0.laneID == id }

        // 4) Bỏ lane khỏi danh sách.
        lanes.removeAll { $0.id == id }

        // 5) Nếu lane REC bị xoá, chuyển sang lane R còn lại.
        if recLaneID == id {
            recLaneID = lanes.first { $0.kind == .record }?.id
        }
        return true
    }

    /// Đổi trạng thái khoá. Khi khoá, mọi thao tác sửa trên lane bị chặn.
    @discardableResult
    public mutating func setLaneLocked(id: UUID, locked: Bool) -> Bool {
        guard let index = lanes.firstIndex(where: { $0.id == id }) else { return false }
        lanes[index].isLocked = locked
        return true
    }

    /// Lane có đang khoá không. Dùng để chặn kéo/xoá/trim.
    public func isLaneLocked(id: UUID) -> Bool {
        lane(withID: id)?.isLocked ?? false
    }

    /// Lane chứa cue theo tên có đang khoá không.
    public func isLaneLocked(named name: String) -> Bool {
        lane(named: name)?.isLocked ?? false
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

import Foundation

/// Sắp xếp và bắn cue theo frame. Không chase cue đã qua.
///
/// Hiệu năng: giữ một con trỏ `cursor` thay vì quét toàn bộ danh sách mỗi tick,
/// nên 5000 cue vẫn chỉ tốn O(số cue đến hạn) mỗi tick.
public struct CueScheduler: Sendable {

    /// Cue đã fire trong lượt này.
    private var fired: Set<UUID> = []
    /// Cue Piano đang mở (cần bắn release khi hết duration).
    private var openPiano: [UUID: Int] = [:]
    /// Vị trí quét tiếp theo trong danh sách đã sắp theo frame.
    private var cursor: Int = 0

    public init() {}

    public mutating func reset() {
        fired.removeAll(keepingCapacity: true)
        openPiano.removeAll(keepingCapacity: true)
        cursor = 0
    }

    /// Seek: bỏ trạng thái đã fire, để cue tại đúng frame đích vẫn được bắn.
    /// Các cue TRƯỚC frame đích bị đánh dấu là đã fire — không chase cue đã qua.
    public mutating func seek(to frame: Double, cues: [FlatCue] = []) {
        reset()
        guard !cues.isEmpty else { return }
        cursor = Self.lowerBound(cues, frame: Int(frame.rounded(.down)))
    }

    /// Trả về các cue cần bắn tại `frame`.
    ///
    /// `cues` PHẢI đã sắp theo frame tăng dần (Folder.flattenedCues đảm bảo điều này).
    /// Chỉ những cue có frame <= frame hiện tại mới được xét; con trỏ tiến một chiều.
    public mutating func dueCues(_ cues: [FlatCue], at frame: Double) -> [FlatCue] {
        guard !cues.isEmpty else { return [] }
        // Danh sách đổi (thêm/xoá cue) có thể làm cursor lệch — kẹp lại cho an toàn.
        if cursor > cues.count { cursor = 0 }

        var result: [FlatCue] = []
        while cursor < cues.count {
            let cue = cues[cursor]
            guard Double(cue.placement.frame) <= frame else { break }
            cursor += 1
            guard cue.placement.isEnabled else { continue }
            guard !fired.contains(cue.placement.id) else { continue }
            fired.insert(cue.placement.id)
            result.append(cue)
        }
        return result
    }

    /// Cue Piano cần nhả tại frame hiện tại.
    public mutating func dueReleases(_ cues: [FlatCue], at frame: Double) -> [FlatCue] {
        guard !openPiano.isEmpty else { return [] }
        var result: [FlatCue] = []
        for cue in cues where cue.definition.mode == .piano {
            guard let releaseFrame = openPiano[cue.placement.id] else { continue }
            guard Double(releaseFrame) <= frame else { continue }
            openPiano.removeValue(forKey: cue.placement.id)
            result.append(cue)
        }
        return result
    }

    /// Đánh dấu Piano đang mở, release tại start + duration.
    public mutating func openPiano(_ cue: FlatCue) {
        let release = cue.placement.frame + max(0, cue.placement.durationFrames)
        openPiano[cue.placement.id] = release
    }

    /// Xoá một cue khỏi trạng thái Piano đang mở (khi cue bị xoá giữa lúc phát).
    public mutating func cancelPiano(_ placementID: UUID) {
        openPiano.removeValue(forKey: placementID)
        fired.remove(placementID)
    }

    public var openPianoCount: Int { openPiano.count }

    /// Index của cue đầu tiên có frame >= target (binary search).
    public static func lowerBound(_ cues: [FlatCue], frame: Int) -> Int {
        var low = 0
        var high = cues.count
        while low < high {
            let mid = (low + high) / 2
            if cues[mid].placement.frame < frame {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }
}

import Foundation

/// Sắp xếp và bắn cue theo frame. Không chase cue đã qua.
///
/// Vì sao không dùng con trỏ index: trong show thật, cue bị thêm/xoá NGAY TRONG LÚC PHÁT
/// (ghi đè, xoá cue hỏng, bật/tắt cue). Con trỏ index trỏ lệch khi mảng đổi -> mất cue
/// phía sau hoặc bắn lại cue vừa qua, cả hai đều là lỗi show-stopping.
///
/// Ở đây tiến theo DẢI FRAME: mỗi tick chỉ xét các cue có frame trong `(scanFrame, frame]`.
/// Việc thêm/xoá cue không làm lệch dải, và binary search giữ chi phí O(log n + số cue đến hạn).
public struct CueScheduler: Sendable {

    /// Piano đang mở: cần bắn note off khi hết duration hoặc khi transport bị ngắt.
    /// Giữ cả `FlatCue` để vẫn nhả được note dù cue đã bị xoá khỏi danh sách.
    public struct OpenPiano: Sendable, Equatable {
        public var releaseFrame: Int
        public var cue: FlatCue
    }

    /// Cue đã fire trong lượt này (chống trùng khi cùng placement xuất hiện nhiều lần).
    private var fired: Set<UUID> = []
    /// Piano đang mở, khoá theo placement ID.
    private var openPiano: [UUID: OpenPiano] = [:]
    /// Frame nguyên cao nhất đã xét. nil = chưa có mốc (mọi cue đều ở tương lai).
    private var scanFrame: Int?
    /// Placement đã biết ở lần xét trước — dùng để nhận ra cue MỚI trong lúc phát.
    /// nil = chưa có baseline (ngay sau seek); lần xét đầu tiên sẽ dựng baseline.
    private var known: Set<UUID>?
    /// Revision nội dung Bài tại lần xét trước (do engine cung cấp).
    private var lastRevision: UInt64?

    public init() {}

    /// Xoá trạng thái fire. KHÔNG tự nhả Piano — engine phải gọi `takeOpenPiano()`
    /// trước và bắn release, nếu không Resolume sẽ treo note/clip.
    public mutating func reset() {
        fired.removeAll(keepingCapacity: true)
        openPiano.removeAll(keepingCapacity: true)
        scanFrame = nil
        known = nil
        lastRevision = nil
    }

    /// Seek: bỏ trạng thái đã fire, để cue tại đúng frame đích vẫn được bắn.
    /// Các cue TRƯỚC frame đích không bao giờ được bắn — không chase cue đã qua.
    public mutating func seek(to frame: Double, cues: [FlatCue] = [], revision: UInt64? = nil) {
        reset()
        // Lùi một frame để cue nằm đúng frame đích vẫn thuộc dải kế tiếp.
        // Chặn NaN/infinity: `Int(NaN)` trap và làm sập engine giữa show.
        scanFrame = safeFrame(frame) - 1
        // KHÔNG dựng `known` ở đây: seek xảy ra rất thường (scrub, tua liên tục) và
        // dựng Set 5000 cue mỗi lần sẽ biến seek thành O(n) — đúng thứ cần tránh.
        // `known == nil` nghĩa là chưa có mốc; xem `adoptNewCues`.
        known = nil
        lastRevision = revision
    }

    /// Trả về các cue cần bắn tại `frame`.
    ///
    /// `cues` PHẢI đã sắp theo frame tăng dần (`Folder.flattenedCues` đảm bảo điều này).
    /// Chỉ cue có frame nằm trong `(scanFrame, frame]` mới được xét.
    public mutating func dueCues(_ cues: [FlatCue], at frame: Double, revision: UInt64? = nil) -> [FlatCue] {
        guard !cues.isEmpty else { return [] }

        let current = safeFrame(frame)
        // Nội dung Bài đổi giữa lúc phát: cue MỚI nằm ở/ sau playhead là cue vừa ghi
        // (hành động đã xảy ra bên Resolume), không được bắn lại trong cùng lượt.
        if let revision, revision != lastRevision {
            adoptNewCues(cues, currentFrame: current)
            lastRevision = revision
        }
        let from = (scanFrame ?? -1) + 1
        guard current >= from else { return [] }
        scanFrame = current

        let lower = Self.lowerBound(cues, frame: from)
        let upper = Self.upperBound(cues, frame: Double(current))
        guard lower < upper else { return [] }

        var result: [FlatCue] = []
        result.reserveCapacity(upper - lower)
        for index in lower..<upper {
            let cue = cues[index]
            guard cue.placement.isEnabled else { continue }
            guard !fired.contains(cue.placement.id) else { continue }
            fired.insert(cue.placement.id)
            result.append(cue)
        }
        return result
    }

    /// Cue Piano cần nhả tại frame hiện tại. Đọc từ `openPiano` (không phụ thuộc `cues`),
    /// nên xoá cue giữa lúc phát vẫn nhả được note.
    public mutating func dueReleases(at frame: Double) -> [FlatCue] {
        guard !openPiano.isEmpty else { return [] }
        let dueIDs = openPiano.filter { Double($0.value.releaseFrame) <= frame }.keys
        guard !dueIDs.isEmpty else { return [] }
        var released: [FlatCue] = []
        released.reserveCapacity(dueIDs.count)
        for id in dueIDs {
            if let entry = openPiano.removeValue(forKey: id) { released.append(entry.cue) }
        }
        return Self.sortedByFrame(released)
    }

    /// Overload tương thích: bỏ qua `cues` vì danh sách Piano đang mở được giữ nội bộ.
    public mutating func dueReleases(_ cues: [FlatCue], at frame: Double) -> [FlatCue] {
        dueReleases(at: frame)
    }

    /// Lấy toàn bộ Piano đang mở để nhả khi transport bị ngắt (pause/stop/seek/đổi Bài).
    public mutating func takeOpenPiano() -> [FlatCue] {
        let pending = Self.sortedByFrame(openPiano.values.map(\.cue))
        openPiano.removeAll(keepingCapacity: true)
        return pending
    }

    /// Piano đang mở nhưng placement không còn tồn tại (cue bị xoá) -> phải nhả.
    public mutating func takeOpenPiano(notIn placementIDs: Set<UUID>) -> [FlatCue] {
        let orphanIDs = openPiano.keys.filter { !placementIDs.contains($0) }
        guard !orphanIDs.isEmpty else { return [] }
        var released: [FlatCue] = []
        released.reserveCapacity(orphanIDs.count)
        for id in orphanIDs {
            if let entry = openPiano.removeValue(forKey: id) { released.append(entry.cue) }
        }
        return Self.sortedByFrame(released)
    }

    /// Đánh dấu Piano đang mở, release tại start + duration.
    public mutating func openPiano(_ cue: FlatCue) {
        let release = cue.placement.frame + max(0, cue.placement.durationFrames)
        openPiano[cue.placement.id] = OpenPiano(releaseFrame: release, cue: cue)
    }

    /// Xoá một cue khỏi trạng thái Piano đang mở (khi cue bị xoá giữa lúc phát).
    @discardableResult
    public mutating func cancelPiano(_ placementID: UUID) -> FlatCue? {
        fired.remove(placementID)
        return openPiano.removeValue(forKey: placementID)?.cue
    }

    public var openPianoCount: Int { openPiano.count }

    public var openPianoPlacementIDs: Set<UUID> { Set(openPiano.keys) }

    // MARK: - Tìm kiếm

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

    /// Index của cue đầu tiên có frame > target (binary search) — dùng cho "cue kế tiếp".
    public static func upperBound(_ cues: [FlatCue], frame: Double) -> Int {
        var low = 0
        var high = cues.count
        while low < high {
            let mid = (low + high) / 2
            if Double(cues[mid].placement.frame) <= frame {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    // MARK: - Nội bộ

    private func safeFrame(_ frame: Double) -> Int {
        guard frame.isFinite else { return 0 }
        return Int(max(0, frame).rounded(.down))
    }

    /// Ghi nhận cue mới xuất hiện kể từ lần xét trước.
    ///
    /// Chỉ cue mới có frame <= playhead hiện tại mới bị đánh dấu đã fire. Cue mới ở tương lai
    /// vẫn fire bình thường. Nhờ vậy REC không tự bắn lại lệnh vừa ghi, còn cue thêm tay
    /// phía trước vẫn không bị "chase".
    private mutating func adoptNewCues(_ cues: [FlatCue], currentFrame: Int) {
        var current = Set<UUID>()
        current.reserveCapacity(cues.count)
        let baseline = known
        for cue in cues {
            current.insert(cue.placement.id)
            guard cue.placement.frame <= currentFrame else { continue }
            // Không có baseline (vừa seek) thì coi mọi cue đã ở/ trước playhead là đã xử lý:
            // dải frame đã chặn cue cũ, nên chỉ cue vừa ghi tại đúng frame này bị bỏ qua.
            if baseline?.contains(cue.placement.id) != true {
                fired.insert(cue.placement.id)
            }
        }
        known = current
    }

    /// Thứ tự nhả note phải tất định: cùng releaseFrame thì theo placement ID.
    private static func sortedByFrame(_ cues: [FlatCue]) -> [FlatCue] {
        cues.sorted { lhs, rhs in
            if lhs.placement.frame != rhs.placement.frame {
                return lhs.placement.frame < rhs.placement.frame
            }
            return lhs.placement.id.uuidString < rhs.placement.id.uuidString
        }
    }
}

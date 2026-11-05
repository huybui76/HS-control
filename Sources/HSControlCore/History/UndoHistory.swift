import Foundation

/// Undo dạng snapshot của Folder.
///
/// Vì sao snapshot chứ không phải command: một thao tác như "dời 30 clip" hoặc "một phiên REC"
/// phải hoàn tác trong MỘT bước và phải đúng tuyệt đối. Snapshot đổi bộ nhớ lớn hơn
/// nhưng dự đoán được — đúng ưu tiên của app live show.
///
/// Max 60 bước. Không lưu snapshot của Bài khác.
public final class UndoHistory: @unchecked Sendable {

    public struct Entry: Sendable {
        public var label: String
        public var folder: Folder
    }

    public static let defaultLimit = 60

    private let lock = NSLock()
    private var undoStack: [Entry] = []
    private var redoStack: [Entry] = []
    private let limit: Int

    public init(limit: Int = UndoHistory.defaultLimit) {
        self.limit = max(1, limit)
    }

    public var canUndo: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !undoStack.isEmpty
    }

    public var canRedo: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !redoStack.isEmpty
    }

    public var undoLabel: String? {
        lock.lock()
        defer { lock.unlock() }
        return undoStack.last?.label
    }

    public var redoLabel: String? {
        lock.lock()
        defer { lock.unlock() }
        return redoStack.last?.label
    }

    public var depth: Int {
        lock.lock()
        defer { lock.unlock() }
        return undoStack.count
    }

    /// Gọi TRƯỚC khi sửa. `state` là trạng thái hiện tại cần quay lại.
    public func record(_ state: Folder, label: String) {
        lock.lock()
        defer { lock.unlock() }
        undoStack.append(Entry(label: label, folder: state))
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
        redoStack.removeAll(keepingCapacity: true)
    }

    /// Trả về trạng thái trước đó và đẩy `current` vào redo.
    public func undo(current: Folder) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = undoStack.popLast() else { return nil }
        redoStack.append(Entry(label: entry.label, folder: current))
        if redoStack.count > limit { redoStack.removeFirst(redoStack.count - limit) }
        return entry
    }

    public func redo(current: Folder) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = redoStack.popLast() else { return nil }
        undoStack.append(Entry(label: entry.label, folder: current))
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
        return entry
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        undoStack.removeAll(keepingCapacity: true)
        redoStack.removeAll(keepingCapacity: true)
    }
}

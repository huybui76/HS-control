import Foundation

/// Cổng ghi OSC thành cue.
///
/// Quy tắc:
/// - REC + Play mới ghi.
/// - Overdub: giữ cue cũ, thêm cue mới.
/// - Overwrite: xoá MỘT LẦN phạm vi sẽ ghi khi bắt đầu phiên, không xoá mỗi packet.
/// - Dedupe: cùng address + args + frame -> một cue.
/// - Cả phiên REC = MỘT undo step.
public final class Recorder: @unchecked Sendable {

    public enum Mode: String, Codable, Sendable {
        case overdub
        case overwrite
    }

    public enum NoteMode: String, Codable, Sendable {
        /// Nhả nhanh (< 500ms) = Trigger, giữ >= 500ms = Piano.
        case auto
        case trigger
        case piano
    }

    public struct Session: Sendable, Equatable {
        public var startedAtFrame: Int
        public var mode: Mode
        public var laneName: String
    }

    private struct DedupeKey: Hashable {
        var address: String
        var argsKey: String
        var frame: Int
    }

    private let lock = NSLock()
    private var session: Session?
    private var seen: Set<DedupeKey> = []
    /// Snapshot placements lúc bắt đầu phiên — dùng để tạo đúng MỘT undo step.
    private var snapshotPlacements: [CuePlacement] = []
    private var snapshotCues: [CueDefinition] = []

    public var filterPreset: RecFilterPreset = .connect
    public var filterRegex: String = ""
    public var midiTemplate: String = "/midi/note/{n}"
    public var noteMode: NoteMode = .auto

    public init() {}

    public var isRecording: Bool {
        lock.lock()
        defer { lock.unlock() }
        return session != nil
    }

    public var currentSession: Session? {
        lock.lock()
        defer { lock.unlock() }
        return session
    }

    /// Bắt đầu phiên. `overwriteRange` chỉ dùng cho mode .overwrite:
    /// xoá cue trong khoảng [from, to] MỘT LẦN ngay bây giờ.
    public func begin(
        folder: inout Folder,
        atFrame frame: Int,
        laneName: String,
        mode: Mode,
        overwriteRange: Range<Int>? = nil
    ) {
        lock.lock()
        defer { lock.unlock() }
        guard session == nil else { return }

        snapshotPlacements = folder.placements
        snapshotCues = folder.cues
        seen.removeAll(keepingCapacity: true)

        if mode == .overwrite, let range = overwriteRange {
            folder.placements.removeAll { range.contains($0.frame) }
        }

        session = Session(startedAtFrame: frame, mode: mode, laneName: laneName)
    }

    /// Kết thúc phiên. Trả về snapshot TRƯỚC phiên để caller đẩy một undo step.
    /// nil nếu không có phiên nào.
    public func end() -> (placements: [CuePlacement], cues: [CueDefinition])? {
        lock.lock()
        defer { lock.unlock() }
        guard session != nil else { return nil }
        session = nil
        defer {
            seen.removeAll(keepingCapacity: true)
            snapshotPlacements = []
            snapshotCues = []
        }
        return (snapshotPlacements, snapshotCues)
    }

    /// Huỷ phiên, khôi phục nguyên trạng.
    public func cancel(folder: inout Folder) {
        lock.lock()
        defer { lock.unlock() }
        guard session != nil else { return }
        folder.placements = snapshotPlacements
        folder.cues = snapshotCues
        session = nil
        seen.removeAll(keepingCapacity: true)
        snapshotPlacements = []
        snapshotCues = []
    }

    /// Nhận OSC trong phiên REC. Trả về placement mới nếu có ghi.
    @discardableResult
    public func ingest(
        folder: inout Folder,
        message: OSCMessage,
        frame: Int,
        laneName: String?
    ) -> CuePlacement? {
        lock.lock()
        guard let active = session else {
            lock.unlock()
            return nil
        }
        let preset = filterPreset
        let regex = filterRegex
        lock.unlock()

        guard OSCFilter.passes(message.address, preset: preset, regex: regex) else { return nil }

        let argsKey = message.args.map(\.displayText).joined(separator: "|")
        let key = DedupeKey(address: message.address, argsKey: argsKey, frame: frame)

        lock.lock()
        defer { lock.unlock() }
        guard session != nil else { return nil }
        guard !seen.contains(key) else { return nil }
        seen.insert(key)

        let lane = laneName ?? active.laneName
        let definition = CueDefinition(
            name: Self.cueName(from: message.address),
            address: message.address,
            args: message.args,
            mode: .trigger
        )
        folder.cues.append(definition)
        let placement = CuePlacement(
            cueID: definition.id,
            frame: frame,
            durationFrames: 0,
            laneName: lane
        )
        folder.placements.append(placement)
        return placement
    }

    /// Tên cue gợi ý từ address: /composition/layers/1/clips/3/connect -> "L1 C3".
    public static func cueName(from address: String) -> String {
        let parts = address.split(separator: "/").map(String.init)
        if let layersIndex = parts.firstIndex(of: "layers"),
           layersIndex + 3 < parts.count,
           parts[layersIndex + 2] == "clips" {
            return "L\(parts[layersIndex + 1]) C\(parts[layersIndex + 3])"
        }
        if let columnsIndex = parts.firstIndex(of: "columns"), columnsIndex + 1 < parts.count {
            return "Column \(parts[columnsIndex + 1])"
        }
        return parts.last.map { "/" + $0 } ?? address
    }

    /// MIDI note -> OSC address từ template. `{n}` = note, `{c}` = channel (1-16).
    public func addressForMIDI(note: Int, channel: Int, velocity: Int = 127) -> String {
        midiTemplate
            .replacingOccurrences(of: "{n}", with: String(note))
            .replacingOccurrences(of: "{c}", with: String(channel))
            .replacingOccurrences(of: "{v}", with: String(velocity))
    }
}

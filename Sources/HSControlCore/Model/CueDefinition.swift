import Foundation

/// Chế độ của cue khi phát lại.
public enum CueMode: String, Codable, CaseIterable, Sendable {
    /// Bắn OSC đúng một lần tại frame.
    case trigger
    /// Bắn OSC lúc bắt đầu, bắn piano-off lúc kết thúc.
    case piano
    /// V1: chỉ ghi/hiển thị/lưu. Không playback automation.
    case float

    public var label: String {
        switch self {
        case .trigger: return "Trigger"
        case .piano: return "Piano"
        case .float: return "Float"
        }
    }
}

/// Định nghĩa cue — dùng chung giữa các placement, có thể copy sang Bài khác.
public struct CueDefinition: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var address: String
    public var args: [OSCArg]
    public var mode: CueMode
    public var color: String?
    public var note: String?
    /// Args gửi khi nhả Piano. Rỗng = tự suy ra (xem PianoLogic).
    public var releaseArgs: [OSCArg]?
    /// Nguồn (template) đã sinh ra definition này, nếu đây là bản sao instance.
    ///
    /// nil = cue "gốc": template do người dùng tạo, hoặc cue được REC ghi vào timeline.
    /// Khác nil = instance sinh ra khi kéo template vào timeline. Nhờ vậy sửa/xoá một
    /// instance không bao giờ chạm tới template trong danh sách Bài.
    /// File cũ không có field này -> decode ra nil (tương thích ngược).
    public var templateID: UUID?

    public init(
        id: UUID = UUID(),
        name: String,
        address: String,
        args: [OSCArg] = [],
        mode: CueMode = .trigger,
        color: String? = nil,
        note: String? = nil,
        releaseArgs: [OSCArg]? = nil,
        templateID: UUID? = nil
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.args = args
        self.mode = mode
        self.color = color
        self.note = note
        self.releaseArgs = releaseArgs
        self.templateID = templateID
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        address = (try? c.decode(String.self, forKey: .address)) ?? ""
        args = (try? c.decode([OSCArg].self, forKey: .args)) ?? []
        mode = (try? c.decode(CueMode.self, forKey: .mode)) ?? .trigger
        color = try? c.decodeIfPresent(String.self, forKey: .color)
        note = try? c.decodeIfPresent(String.self, forKey: .note)
        releaseArgs = try? c.decodeIfPresent([OSCArg].self, forKey: .releaseArgs)
        templateID = try? c.decodeIfPresent(UUID.self, forKey: .templateID)
    }
}

/// Vị trí cue trên timeline của một Bài. Thời gian LƯU BẰNG FRAME, không phải giây.
public struct CuePlacement: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var cueID: UUID
    public var frame: Int
    public var durationFrames: Int
    public var laneName: String
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        cueID: UUID,
        frame: Int,
        durationFrames: Int = 0,
        laneName: String,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.cueID = cueID
        self.frame = max(0, frame)
        self.durationFrames = max(0, durationFrames)
        self.laneName = laneName
        self.isEnabled = isEnabled
    }

    public var endFrame: Int { frame + durationFrames }
}

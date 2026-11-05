import Foundation

/// Frame rate của project. Chỉ hỗ trợ các mức dùng trong show (24/25/30/60).
public enum FPS: Int, Codable, CaseIterable, Sendable, Identifiable {
    case fps24 = 24
    case fps25 = 25
    case fps30 = 30
    case fps60 = 60

    public var id: Int { rawValue }

    /// Giá trị double dùng trong mọi phép tính frame <-> giây.
    public var value: Double { Double(rawValue) }

    public var label: String { "\(rawValue) fps" }

    public static let `default`: FPS = .fps30
}

/// Toàn bộ toán timecode. Không phụ thuộc UI, không phụ thuộc đồng hồ hệ thống.
public enum FrameMath {

    /// HH:MM:SS:FF — giống hệt định dạng của HS TIMECODE cũ.
    /// Dùng floor (không round) để số frame hiển thị không bao giờ "nhảy cóc".
    public static func timecodeString(frame: Double, fps: FPS) -> String {
        let clamped = max(0, frame.isFinite ? frame : 0)
        let totalFrames = Int(clamped.rounded(.down))
        let rate = fps.rawValue
        // frame có thể vượt Int.max nếu bị seek rác; chặn để không trap.
        guard totalFrames >= 0 else { return "00:00:00:00" }
        let frames = totalFrames % rate
        let totalSeconds = totalFrames / rate
        let seconds = totalSeconds % 60
        let minutes = (totalSeconds / 60) % 60
        let hours = totalSeconds / 3600
        return String(format: "%02d:%02d:%02d:%02d", hours, minutes, seconds, frames)
    }

    /// Nhận "HH:MM:SS:FF", "MM:SS:FF", "SS:FF" hoặc số giây thập phân.
    /// Trả về frame (Double). Chuỗi rỗng/không hợp lệ -> nil.
    public static func parse(_ raw: String, fps: FPS) -> Double? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.contains(":") {
            let parts = text.split(separator: ":", omittingEmptySubsequences: false)
            var values: [Int] = parts.map { Int($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
            while values.count < 4 { values.insert(0, at: 0) }
            let h = values[0], m = values[1], s = values[2], f = values[3]
            let total = (((h * 60) + m) * 60 + s) * fps.rawValue + f
            return Double(max(0, total))
        }
        guard let seconds = Double(text), seconds.isFinite else { return nil }
        return secondsToFrames(max(0, seconds), fps: fps)
    }

    public static func secondsToFrames(_ seconds: Double, fps: FPS) -> Double {
        seconds * fps.value
    }

    public static func framesToSeconds(_ frames: Double, fps: FPS) -> Double {
        frames / fps.value
    }

    /// Làm tròn về frame gần nhất — dùng cho seek theo pixel/chuột.
    public static func snapped(_ frame: Double) -> Double {
        frame.rounded()
    }

    /// timeline = timelineStart + (audioPosition - sourceStart)
    ///
    /// KHÔNG chia cho playback rate: ánh xạ source <-> timeline là cố định.
    /// Rate chỉ quyết định tốc độ cả hai cùng tiến theo thời gian thực.
    public static func timelineSeconds(
        audioPosition: Double,
        timelineStart: Double,
        sourceStart: Double
    ) -> Double {
        timelineStart + (audioPosition - sourceStart)
    }

    /// Ngược của `timelineSeconds`: vị trí sample cần seek tới.
    public static func audioPosition(
        timelineSeconds: Double,
        timelineStart: Double,
        sourceStart: Double
    ) -> Double {
        sourceStart + (timelineSeconds - timelineStart)
    }
}

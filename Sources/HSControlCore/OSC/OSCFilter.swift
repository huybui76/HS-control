import Foundation

/// Bộ lọc quyết định OSC message nào được ghi thành cue / được học.
///
/// Giữ đúng hành vi bản Electron: preset "connect" là mặc định và bỏ toàn bộ telemetry.
public enum OSCFilter {

    /// Địa chỉ telemetry không bao giờ được biến thành cue.
    /// Giữ y nguyên danh sách regex của bản Electron.
    private static let noisePatterns: [NSRegularExpression] = {
        let patterns = [
            "/position/?$",
            "/position/",
            "/values$",
            "/speed$",
            "/bypass$",
            "/connected$",
            "/masterfader$",
            "^/composition/tempocontroller\\b"
        ]
        return patterns.compactMap {
            try? NSRegularExpression(pattern: $0, options: [.caseInsensitive])
        }
    }()

    /// Phân đoạn bị chặn tuyệt đối khi đọc input filter (giống osc-input-filter.js).
    private static let blockedSegments: Set<String> = [
        "position", "transport", "tempocontroller", "audio", "dashboard"
    ]

    public static func isNoise(_ address: String) -> Bool {
        let range = NSRange(address.startIndex..<address.endIndex, in: address)
        return noisePatterns.contains { $0.firstMatch(in: address, options: [], range: range) != nil }
    }

    /// Message có phải lệnh "bật clip/cột" chuẩn của Resolume không.
    public static func isConnectCommand(_ address: String) -> Bool {
        let parts = address.split(separator: "/", omittingEmptySubsequences: false)
        if address.hasSuffix("/connect") {
            // /composition/layers/N/clips/M/connect
            if parts.count == 8, parts[1] == "composition", parts[2] == "layers",
               Self.isIndex(String(parts[3])), parts[4] == "clips",
               Self.isIndex(String(parts[5])), parts[6] == "connect" {
                return true
            }
            // /composition/columns/N/connect
            if parts.count == 5, parts[1] == "composition", parts[2] == "columns",
               Self.isIndex(String(parts[3])), parts[4] == "connect" {
                return true
            }
        }
        // Chấp nhận mọi address kết thúc bằng /connect ở preset "connect" (hành vi cũ).
        return address.lowercased().hasSuffix("/connect")
    }

    public static func isColumnConnect(_ address: String) -> Bool {
        let parts = address.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 5 && parts[1] == "composition" && parts[2] == "columns"
            && Self.isIndex(String(parts[3])) && parts[4] == "connect"
    }

    /// Áp preset lọc. `regex` chỉ dùng khi preset == .regex.
    public static func passes(
        _ address: String,
        preset: RecFilterPreset,
        regex: String = ""
    ) -> Bool {
        switch preset {
        case .connect:
            return address.lowercased().hasSuffix("/connect")
        case .connectColumns:
            return isConnectCommand(address) || isColumnConnect(address)
        case .all:
            return !isNoise(address)
        case .regex:
            guard !regex.isEmpty, let expression = try? NSRegularExpression(pattern: regex, options: [.caseInsensitive]) else {
                return false
            }
            let range = NSRange(address.startIndex..<address.endIndex, in: address)
            return expression.firstMatch(in: address, options: [], range: range) != nil
        }
    }

    /// Chặn cứng các nhánh telemetry trước khi message vào bất kỳ pipeline nào.
    public static func isBlockedAddress(_ address: String) -> Bool {
        let lower = address.lowercased()
        for segment in lower.split(separator: "/") {
            if blockedSegments.contains(String(segment)) { return true }
        }
        return false
    }

    private static func isIndex(_ text: String) -> Bool {
        guard let first = text.first, first.isNumber, first != "0" || text == "0" else { return false }
        return text.allSatisfy(\.isNumber)
    }

    public static func description(for preset: RecFilterPreset) -> String {
        switch preset {
        case .connect:
            return "Chỉ ghi địa chỉ kết thúc bằng /connect (lệnh bật clip)."
        case .connectColumns:
            return "Ghi clip connect và connect cột."
        case .all:
            return "Ghi gần như tất cả, bỏ phản hồi tần suất cao (position, values, speed…)."
        case .regex:
            return "Regex tuỳ chỉnh của bạn (không cần dấu / bao ngoài)."
        }
    }
}

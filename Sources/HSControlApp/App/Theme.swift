import Foundation
import SwiftUI
import AppKit

/// Truy cập chuỗi bản địa hoá.
///
/// Dùng NSLocalizedString để chạy được cả khi bundle là .app (Bundle.main) và khi `swift run`
/// (bundle resource của SPM). Không hardcode UI string ở bất kỳ view nào.
enum Loc {

    /// Bundle của đúng ngôn ngữ đã chọn (vi/en). Fallback về bundle gốc nếu thiếu.
    private static func localizedBundle(for language: AppLanguage) -> Bundle? {
        #if SWIFT_PACKAGE
        let container = Bundle.module
        #else
        let container = Bundle.main
        #endif
        guard let path = container.path(forResource: language.rawValue, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return nil }
        return bundle
    }

    static func t(_ key: String) -> String {
        if let bundle = localizedBundle(for: .current) {
            let value = bundle.localizedString(forKey: key, value: nil, table: nil)
            if value != key { return value }
        }
        #if SWIFT_PACKAGE
        let fallback = Bundle.module.localizedString(forKey: key, value: key, table: nil)
        return fallback
        #else
        return Bundle.main.localizedString(forKey: key, value: key, table: nil)
        #endif
    }

    static func t(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: t(key), arguments: arguments)
    }
}

/// Bảng màu của app.
///
/// Token nằm trong Assets.xcassets (`bg`, `panel`, `panel2`, `line`, `text`, `dim`, `accent`,
/// `red`, `green`, `blue`, `yellow`) để sau này thêm Light Mode chỉ cần sửa asset.
/// Khi chạy bằng `swift run` (asset chưa compile thành Assets.car), fallback về giá trị sRGB
/// đúng cùng mã màu — không bao giờ hiển thị màu sai.
enum Theme {

    static func color(_ name: String, hex: String) -> Color {
        #if SWIFT_PACKAGE
        if let nsColor = NSColor(named: name, bundle: .module) { return Color(nsColor: nsColor) }
        #endif
        if let nsColor = NSColor(named: name) { return Color(nsColor: nsColor) }
        return Color(hex: hex)
    }

    static let bg = color("bg", hex: "0d0d0f")
    static let panel = color("panel", hex: "16161a")
    static let panel2 = color("panel2", hex: "1c1c21")
    static let line = color("line", hex: "2a2a31")
    static let text = color("text", hex: "d8d8de")
    static let dim = color("dim", hex: "85858f")
    static let accent = color("accent", hex: "ff8a00")
    static let red = color("red", hex: "ff3b3b")
    static let green = color("green", hex: "2ee06f")
    static let blue = color("blue", hex: "4f8cff")
    static let yellow = color("yellow", hex: "ffd24a")

    static let mono = Font.system(size: 13, weight: .medium, design: .monospaced)
    static let monoSmall = Font.system(size: 11, weight: .regular, design: .monospaced)
    static let timecodeFont = Font.system(size: 34, weight: .semibold, design: .monospaced)
    static let timecodeSmall = Font.system(size: 24, weight: .semibold, design: .monospaced)

    static let radius: CGFloat = 6
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r, g, b: Double
        if cleaned.count == 6 {
            r = Double((value >> 16) & 0xFF) / 255
            g = Double((value >> 8) & 0xFF) / 255
            b = Double(value & 0xFF) / 255
        } else {
            r = 1; g = 1; b = 1
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }
}

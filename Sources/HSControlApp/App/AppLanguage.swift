import Foundation
import SwiftUI

/// Ngôn ngữ UI. Mặc định là tiếng Việt theo spec, không phụ thuộc ngôn ngữ hệ thống.
///
/// Lý do không dựa vào Bundle.main.localizedString: trên máy có system language = English,
/// macOS sẽ tự chọn en.lproj, trong khi yêu cầu là **default tiếng Việt**.
/// Người dùng vẫn đổi được sang English trong Settings.
enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case vietnamese = "vi"
    case english = "en"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .vietnamese: return "Tiếng Việt"
        case .english: return "English"
        }
    }

    static let defaultsKey = "com.hs.control.language"

    static var current: AppLanguage {
        guard let raw = UserDefaults.standard.string(forKey: defaultsKey),
              let value = AppLanguage(rawValue: raw) else { return .vietnamese }
        return value
    }

    static func set(_ language: AppLanguage) {
        UserDefaults.standard.set(language.rawValue, forKey: defaultsKey)
        NotificationCenter.default.post(name: .hsLanguageChanged, object: nil)
    }
}

extension Notification.Name {
    static let hsLanguageChanged = Notification.Name("hs.languageChanged")
}

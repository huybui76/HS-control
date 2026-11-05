import AppKit
import SwiftUI
import HSControlCore

/// Quản lý cửa sổ chính ở tầng AppKit.
///
/// Vì sao cần: app show-control phải LUÔN có cửa sổ chính khi khởi động. Nếu để
/// SMALL là một `Scene` thứ hai, macOS có thể khôi phục đúng trạng thái lần chạy
/// trước (chỉ SMALL) và app mở ra mà không có cửa sổ chính.
///
/// Cửa sổ chính không bị release khi đóng (`isReleasedWhenClosed = false`) nên
/// nội dung SwiftUI vẫn sống và mở lại chỉ là `makeKeyAndOrderFront`.
@MainActor
final class MainWindowRegistry {
    static let shared = MainWindowRegistry()

    private weak var window: NSWindow?
    private var languageObserver: NSObjectProtocol?

    private init() {
        // Tiêu đề cửa sổ do AppKit giữ, không tự cập nhật theo `Loc` khi đổi ngôn ngữ.
        languageObserver = NotificationCenter.default.addObserver(
            forName: .hsLanguageChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyTitle() }
        }
    }

    // Không cần removeObserver: singleton sống cùng app, block đã `[weak self]`.

    func register(_ window: NSWindow?) {
        guard let window else { return }
        self.window = window
        window.isReleasedWhenClosed = false
        applyTitle()
    }

    /// Trả false nếu cửa sổ chính chưa từng được tạo (lúc đó dùng thông báo dự phòng).
    @discardableResult
    func show() -> Bool {
        guard let window else { return false }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    var isAvailable: Bool { window != nil }

    private func applyTitle() {
        window?.title = Loc.t("window.main")
    }
}

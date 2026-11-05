import AppKit
import SwiftUI
import HSControlCore

/// Cửa sổ SMALL do AppKit quản lý (không phải Scene).
///
/// Lý do: app chỉ có MỘT Scene (cửa sổ chính) để macOS không bao giờ khôi phục
/// trạng thái "chỉ SMALL mở" và khởi động thiếu cửa sổ chính. SMALL vẫn là cửa sổ
/// thật, có thể ghim luôn trên cùng, và dùng chung `AppModel` với cửa sổ chính.
@MainActor
final class SmallWindowController {

    static let shared = SmallWindowController()

    static let contentSize = NSSize(width: 454, height: 468)

    private var window: NSWindow?
    private var languageObserver: NSObjectProtocol?

    private init() {
        // Tiêu đề do AppKit giữ; đổi ngôn ngữ phải cập nhật lại thủ công.
        languageObserver = NotificationCenter.default.addObserver(
            forName: .hsLanguageChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.window?.title = Loc.t("small.title") }
        }
    }

    // Không cần removeObserver: singleton sống cùng app, block đã `[weak self]`.

    var isVisible: Bool { window?.isVisible ?? false }

    func show(model: AppModel) {
        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: SmallWindow().environment(model))
        hosting.sizingOptions = []

        let window = NSWindow(contentViewController: hosting)
        window.title = Loc.t("small.title")
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor(Theme.bg)
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenAuxiliary)
        window.minSize = NSSize(width: 340, height: 360)
        // Không để macOS khôi phục kích thước cũ (sẽ đè lên 454×468).
        window.setFrameAutosaveName("")
        window.setContentSize(Self.contentSize)
        window.center()

        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

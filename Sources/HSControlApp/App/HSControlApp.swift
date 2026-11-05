import SwiftUI
import AppKit
import HSControlCore

@main
struct HSControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared
    @State private var keyboard = KeyboardHolder()

    // MARK: - Scene

    /// Chỉ MỘT Scene: cửa sổ chính.
    ///
    /// SMALL do `SmallWindowController` (AppKit) quản lý. Nếu để SMALL là Scene thứ hai,
    /// macOS sẽ khôi phục trạng thái lần chạy trước (chỉ SMALL mở) và app khởi động
    /// thiếu cửa sổ chính — không dùng được để vận hành show.
    var body: some Scene {
        Window(Loc.t("window.main"), id: WindowID.main) {
            MainWindow()
                .id(model.language)
                .environment(model)
                .frame(minWidth: 1120, minHeight: 700)
                .background(Theme.bg)
                .preferredColorScheme(.dark)
                .background(WindowAccessor { window in
                    MainWindowRegistry.shared.register(window)
                })
                .onAppear {
                    AppModel.shared.start()
                    appDelegate.register(model: model)
                    // Cửa sổ có thể onAppear lại sau khi bị đóng rồi mở lại.
                    // Monitor phím chỉ được cài MỘT lần, nếu không Space/R sẽ xử lý 2 lần.
                    if keyboard.router == nil {
                        let router = KeyboardRouter(model: model)
                        router.install()
                        keyboard.router = router
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 860)
        .commands { AppCommands(model: model) }
    }
}

/// Giữ router sống cùng vòng đời app.
@MainActor
@Observable
final class KeyboardHolder {
    var router: KeyboardRouter?
}

enum WindowID {
    static let main = "main"
}

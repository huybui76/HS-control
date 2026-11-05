import AppKit
import SwiftUI
import HSControlCore

/// Vòng đời app: single instance, chặn thoát khi REC, dọn tài nguyên realtime.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private weak var model: AppModel?

    func register(model: AppModel) {
        self.model = model
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // Scene chính có thể chưa gắn xong khi callback này chạy; thử lại sau 0.35s
        // để cửa sổ chính luôn hiện (app show-control không được khởi động "mù").
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            MainWindowRegistry.shared.show()
        }
    }

    /// Bấm icon trên Dock khi cửa sổ chính đã đóng -> mở lại đúng cửa sổ cũ.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainWindowRegistry.shared.show()
        return true
    }

    /// Không khôi phục cửa sổ của lần chạy trước.
    ///
    /// Lý do: nếu lần trước user chỉ mở SMALL, macOS sẽ khôi phục đúng trạng thái đó và
    /// app khởi động mà KHÔNG có cửa sổ chính — không dùng được cho vận hành show.
    func applicationShouldRestoreSecureApplicationState(_ app: NSApplication) -> Bool { false }

    func applicationShouldSaveSecureApplicationState(_ app: NSApplication) -> Bool { false }

    /// Chặn thoát khi đang REC để không mất phiên ghi.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.isRecording else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = Loc.t("quit.recordingTitle")
        alert.informativeText = Loc.t("quit.recordingBody")
        alert.addButton(withTitle: Loc.t("quit.stopAndQuit"))
        alert.addButton(withTitle: Loc.t("common.cancel"))
        let response = alert.runModal()
        return response == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // App show-control thường chạy nền với SMALL window; không tự thoát.
        false
    }
}

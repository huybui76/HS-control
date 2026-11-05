import AppKit
import SwiftUI
import HSControlCore

/// Cài đặt phím tắt toàn app bằng NSEvent monitor.
///
/// Vì sao không chỉ dùng SwiftUI `.keyboardShortcut`: các phím đơn (Space, R, S, L, F, C, X, T)
/// cần chắc chắn KHÔNG nuốt ký tự khi user đang gõ trong text field. Monitor kiểm tra
/// `isEditingText` trước khi xử lý.
@MainActor
final class KeyboardRouter {

    private let model: AppModel
    private var monitor: Any?

    init(model: AppModel) {
        self.model = model
    }

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handle(event) ? nil : event
        }
    }

    func uninstall() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// Trả true nếu đã xử lý (nuốt event).
    private func handle(_ event: NSEvent) -> Bool {
        // Không bao giờ nuốt khi đang nhập text.
        guard !isEditingText else { return false }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let hasOption = flags.contains(.option)
        let hasControl = flags.contains(.control)
        if hasControl { return false }
        if hasOption { return false }

        // ⌘ shortcuts của timeline (chỉ khi KHÔNG nhập text).
        if flags.contains(.command) {
            if handleCommand(event) { return true }
            return false
        }

        let shift = flags.contains(.shift)
        let fps = model.transport.fps

        switch event.keyCode {
        case 49: // Space
            model.togglePlay()
            return true
        case 15: // R
            model.toggleRecording()
            return true
        case 1: // S
            model.stop()
            return true
        case 37: // L
            model.toggleLoop()
            return true
        case 3: // F
            model.followPlayhead.toggle()
            return true
        case 8: // C
            model.timelineTool = model.timelineTool == .cut ? .select : .cut
            return true
        case 7: // X
            model.timelineTool = model.timelineTool == .quickCut ? .select : .quickCut
            return true
        case 17: // T
            model.timelineTool = .select
            return true
        case 115: // Home
            model.seek(toFrame: 0)
            return true
        case 123: // ←
            model.nudge(frames: shift ? -fps.value : -1)
            return true
        case 124: // →
            model.nudge(frames: shift ? fps.value : 1)
            return true
        case 51, 117: // Delete / Forward Delete
            model.deleteSelection()
            return true
        default:
            return false
        }
    }

    /// ⌘C/⌘X/⌘V/⌘Z/⇧⌘Z/⌘A cho cue & clip.
    /// Khi đang nhập text, `isEditingText` đã chặn ở trên nên text field vẫn nhận các phím này bình thường.
    private func handleCommand(_ event: NSEvent) -> Bool {
        let shift = event.modifierFlags.contains(.shift)
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c":
            model.copySelection()
            return true
        case "x":
            model.cutSelection()
            return true
        case "v":
            model.pasteSelection()
            return true
        case "a":
            model.selectAllCues()
            return true
        case "z":
            if shift { model.redo() } else { model.undo() }
            return true
        case "d":
            model.duplicateSelection()
            return true
        default:
            return false
        }
    }

    /// First responder có phải NSTextView/NSTextField đang nhận ký tự không.
    private var isEditingText: Bool {
        guard let responder = NSApp.keyWindow?.firstResponder else { return false }
        if let textView = responder as? NSTextView, textView.isEditable { return true }
        if responder is NSTextField { return true }
        if let fieldEditor = responder as? NSTextView, fieldEditor.isFieldEditor { return true }
        return false
    }
}

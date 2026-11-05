import SwiftUI
import AppKit
import HSControlCore

/// Menu của app.
///
/// Quy tắc phím tắt (rất quan trọng):
/// - Nhóm Undo/Redo và Pasteboard GIỮ NGUYÊN mặc định của AppKit để ⌘C/⌘V/⌘Z vẫn hoạt động
///   trong text field. Nếu thay bằng menu riêng cùng key equivalent, việc gõ/sửa text sẽ hỏng.
/// - Các lệnh cue dùng tổ hợp ⌥⌘ để hiển thị trong menu, còn phím "trần" (Space, R, S, L, F, C, X,
///   T, Delete, ⌘C/⌘X/⌘V/⌘Z/⌘A) do `KeyboardRouter` xử lý — nó kiểm tra `isEditingText` trước,
///   nên không bao giờ nuốt ký tự khi đang nhập.
struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(Loc.t("menu.newProject")) { newProject() }
                .keyboardShortcut("n", modifiers: .command)

            Button(Loc.t("menu.open")) { openProject() }
                .keyboardShortcut("o", modifiers: .command)

            Divider()

            Button(Loc.t("menu.save")) { saveProject() }
                .keyboardShortcut("s", modifiers: .command)

            Button(Loc.t("menu.saveAs")) { saveProjectAs() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
        }

        // Menu riêng cho biên tập cue/audio. Dùng ⌥⌘ để không tranh chấp với text field.
        CommandMenu(Loc.t("menu.edit")) {
            Button(Loc.t("menu.copy")) { model.copySelection() }
                .keyboardShortcut("c", modifiers: [.command, .option])
            Button(Loc.t("menu.cut")) { model.cutSelection() }
                .keyboardShortcut("x", modifiers: [.command, .option])
            Button(Loc.t("menu.paste")) { model.pasteSelection() }
                .keyboardShortcut("v", modifiers: [.command, .option])
            Button(Loc.t("menu.duplicate")) { model.duplicateSelection() }
                .keyboardShortcut("d", modifiers: .command)
            Divider()
            Button(Loc.t("menu.delete")) { model.deleteSelection() }
            Button(Loc.t("menu.selectAll")) { model.selectAllCues() }
                .keyboardShortcut("a", modifiers: [.command, .option])
            Divider()
            Button(model.undoTitle.map { Loc.t("menu.undo") + " · " + $0 } ?? Loc.t("menu.undo")) {
                model.undo()
            }
            .keyboardShortcut("z", modifiers: [.command, .option])
            .disabled(!model.canUndo)

            Button(Loc.t("menu.redo")) { model.redo() }
                .keyboardShortcut("z", modifiers: [.command, .option, .shift])
                .disabled(!model.canRedo)
        }

        CommandMenu(Loc.t("menu.transport")) {
            Button(Loc.t("menu.playPause")) { model.togglePlay() }
                .keyboardShortcut("p", modifiers: [.command, .option])
            Button(Loc.t("menu.stop")) { model.stop() }
            Button(Loc.t("menu.toggleRecord")) { model.toggleRecording() }
            Divider()
            Button(Loc.t("menu.loop")) { model.toggleLoop() }
            Button(Loc.t("menu.follow")) { model.followPlayhead.toggle() }
        }

        CommandMenu(Loc.t("menu.view")) {
            Button(Loc.t("menu.zoomIn")) { model.timelinePixelsPerSecond *= 1.25 }
                .keyboardShortcut("+", modifiers: .command)
            Button(Loc.t("menu.zoomOut")) { model.timelinePixelsPerSecond /= 1.25 }
                .keyboardShortcut("-", modifiers: .command)
        }

        CommandMenu(Loc.t("menu.tools")) {
            Button(Loc.t("menu.small")) { openSmallWindow() }
            Divider()
            Button(Loc.t("topbar.convert")) { model.converterVisible = true }
        }
    }

    // MARK: - File

    private func newProject() {
        model.replaceProject(.empty())
    }

    private func openProject() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "hsc") ?? .json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            model.loadProject(from: url)
        }
    }

    private func saveProject() {
        if model.documentURL == nil {
            saveProjectAs()
        } else {
            model.saveProject()
        }
    }

    private func saveProjectAs() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "show.hsc"
        panel.allowedContentTypes = [.init(filenameExtension: "hsc") ?? .json]
        if panel.runModal() == .OK, let url = panel.url {
            model.saveProject(to: url)
        }
    }

    private func openSmallWindow() {
        SmallWindowController.shared.show(model: model)
    }
}

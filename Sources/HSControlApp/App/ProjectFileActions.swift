import AppKit
import UniformTypeIdentifiers
import HSControlCore

/// Thao tác file project dùng chung cho menu và panel trái (tab Lưu / Mở).
///
/// Tách khỏi `AppCommands` để hai nơi không lệch hành vi: cùng một đường mở/lưu,
/// cùng kiểu file `.hsc`, cùng cách xử lý "Save" khi project chưa có URL.
@MainActor
enum ProjectFileActions {

    static var contentType: UTType {
        UTType(filenameExtension: "hsc") ?? .json
    }

    static func newProject(_ model: AppModel) {
        model.replaceProject(.empty())
    }

    static func open(_ model: AppModel) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [contentType]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            model.loadProject(from: url)
        }
    }

    /// Lưu vào URL hiện tại; chưa có URL thì mở "Save As".
    static func save(_ model: AppModel) {
        if model.documentURL == nil {
            saveAs(model)
        } else {
            model.saveProject()
        }
    }

    static func saveAs(_ model: AppModel) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "show.hsc"
        panel.allowedContentTypes = [contentType]
        if panel.runModal() == .OK, let url = panel.url {
            model.saveProject(to: url)
        }
    }
}

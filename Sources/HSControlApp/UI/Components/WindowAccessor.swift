import AppKit
import SwiftUI

/// Cho phép một SwiftUI view lấy NSWindow của chính nó (dùng cho SMALL always-on-top).
struct WindowAccessor: NSViewRepresentable {
    let onResolve: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            onResolve(view.window)
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            onResolve(view.window)
        }
    }
}

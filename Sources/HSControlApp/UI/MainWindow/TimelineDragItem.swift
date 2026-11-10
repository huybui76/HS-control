import AppKit

/// Payload kéo nội bộ từ panel trái (cue template / audio) sang timeline.
///
/// Vì sao không dùng `NSItemProvider(object: NSString)`: kiểu của NSString là
/// `public.utf8-plain-text`, nên timeline không phân biệt được với text kéo từ app khác.
/// Ở đây khai báo một UTI riêng để chỉ timeline của HS Control nhận.
///
/// Chỉ cần chiều GHI: timeline đọc lại payload dạng chuỗi từ pasteboard.
final class TimelineDragItem: NSObject, NSItemProviderWriting {

    static let typeIdentifier = "com.hs.control.timeline-item"

    static var writableTypeIdentifiersForItemProvider: [String] { [typeIdentifier] }

    let payload: String

    init(payload: String) {
        self.payload = payload
    }

    func loadData(
        withTypeIdentifier typeIdentifier: String,
        forItemProviderCompletionHandler completionHandler: @escaping (Data?, Error?) -> Void
    ) -> Progress? {
        completionHandler(Data(payload.utf8), nil)
        return nil
    }

    static func makeProvider(_ payload: String) -> NSItemProvider {
        NSItemProvider(object: TimelineDragItem(payload: payload))
    }

    static var pasteboardType: NSPasteboard.PasteboardType {
        NSPasteboard.PasteboardType(typeIdentifier)
    }
}

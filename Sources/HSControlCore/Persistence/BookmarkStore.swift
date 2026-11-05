import Foundation

/// Bookmark security-scoped cho file audio.
///
/// Không lưu absolute path làm dữ liệu chính. Bookmark cho phép mở lại file
/// sau khi app khởi động lại (kể cả khi chưa sandbox, vẫn là nguồn sự thật duy nhất).
public enum BookmarkStore {

    public enum BookmarkError: Error, Sendable {
        case createFailed(String)
        case resolveFailed(String)
        case accessDenied
    }

    /// Tạo bookmark. `url` phải là URL đang có quyền truy cập.
    public static func makeBookmark(for url: URL) throws -> Data {
        do {
            return try url.bookmarkData(
                options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        } catch {
            // Một số volume/đường dẫn không hỗ trợ security scope; fallback bookmark thường
            // để ít nhất vẫn giữ được tham chiếu.
            if let fallback = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                return fallback
            }
            throw BookmarkError.createFailed("\(error)")
        }
    }

    /// Resolve bookmark. Caller phải gọi `stopAccessing` khi xong (xem `resolveStoppable`).
    public static func resolve(_ data: Data) throws -> (url: URL, isStale: Bool) {
        var isStale = false
        do {
            let url = try URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            return (url, isStale)
        } catch {
            // Thử không security scope (bookmark được tạo bởi fallback ở trên).
            do {
                let url = try URL(
                    resolvingBookmarkData: data,
                    options: [],
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                )
                return (url, isStale)
            } catch {
                throw BookmarkError.resolveFailed("\(error)")
            }
        }
    }

    /// Resolve kèm quyền truy cập đã bật. Caller PHẢI gọi stop khi xong.
    public static func resolveStoppable(_ data: Data) throws -> (url: URL, isStale: Bool, stop: @Sendable () -> Void) {
        let resolved = try resolve(data)
        let didStart = resolved.url.startAccessingSecurityScopedResource()
        let url = resolved.url
        let stop: @Sendable () -> Void = {
            if didStart { url.stopAccessingSecurityScopedResource() }
        }
        return (url, resolved.isStale, stop)
    }

    /// Làm mới bookmark khi bị stale.
    public static func refresh(for url: URL) -> Data? {
        try? makeBookmark(for: url)
    }
}

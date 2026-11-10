import Foundation
import CoreGraphics
import HSControlCore

/// Cuộn timeline theo hai trục — hoàn toàn TÁCH khỏi zoom.
///
/// Zoom đổi `pixelsPerSecond` (bao nhiêu pixel cho một giây). Cuộn ngang chỉ đổi
/// `viewStartSeconds` (bắt đầu nhìn từ giây nào). Cuộn dọc chỉ đổi `verticalScrollOffset`
/// (lệch pixel của lane đầu tiên). Không hàm nào ở đây chạm timestamp dữ liệu.
extension AppModel {

    /// Nội dung dài tối thiểu để cuộn được — khớp "180s chỉ là khung nhìn mặc định".
    static let minTimelineContentSeconds: Double = 180

    /// Điểm cuối nội dung Bài đang mở (giây). Không nhỏ hơn khung mặc định.
    var timelineContentSeconds: Double {
        guard let folder = activeFolder else { return Self.minTimelineContentSeconds }
        return max(Self.minTimelineContentSeconds, folder.contentEndSeconds(fps: transport.fps))
    }

    /// Vị trí cuộn ngang xa nhất để không cuộn quá cuối nội dung.
    func maxViewStartSeconds(visibleSeconds: Double) -> Double {
        max(0, timelineContentSeconds - max(1, visibleSeconds))
    }

    /// Cuộn ngang tới một mốc giây, kẹp trong [0, maxViewStart].
    ///
    /// KHÔNG đổi zoom, không đổi timestamp cue/audio, không đổi duration project.
    func scrollTimeline(toStartSeconds seconds: Double, visibleSeconds: Double) {
        guard seconds.isFinite else { return }
        viewStartSeconds = min(max(0, seconds), maxViewStartSeconds(visibleSeconds: visibleSeconds))
    }

    /// Cuộn ngang tương đối theo giây.
    func scrollTimeline(bySeconds delta: Double, visibleSeconds: Double) {
        scrollTimeline(toStartSeconds: viewStartSeconds + delta, visibleSeconds: visibleSeconds)
    }

    /// Cuộn dọc. `contentHeight`/`viewportHeight` do view đo (tổng chiều cao lane và
    /// vùng nhìn), nên model không cần biết hệ số chiều cao lane.
    func scrollTimelineVertically(byPoints delta: Double, contentHeight: Double, viewportHeight: Double) {
        guard delta.isFinite, contentHeight.isFinite, viewportHeight.isFinite else { return }
        let limit = max(0, contentHeight - viewportHeight)
        verticalScrollOffset = min(max(0, verticalScrollOffset + delta), limit)
    }

    /// Đặt tuyệt đối vị trí cuộn dọc (dùng cho scrollbar kéo knob).
    func setTimelineVerticalOffset(_ offset: Double, contentHeight: Double, viewportHeight: Double) {
        guard offset.isFinite else { return }
        let limit = max(0, contentHeight - viewportHeight)
        verticalScrollOffset = min(max(0, offset), limit)
    }
}

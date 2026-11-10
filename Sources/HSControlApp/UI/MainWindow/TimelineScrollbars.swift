import AppKit
import HSControlCore

/// Hai scrollbar THẬT của vùng timeline (ngang + dọc).
///
/// Vì sao tự vẽ thay vì dùng `NSScroller`/`NSScrollView`: timeline vẽ nội dung bằng
/// Core Graphics trong một view duy nhất, còn ruler phải ghim ở đỉnh. Bọc NSScrollView
/// lên toàn view sẽ làm ruler trôi theo lane và kéo theo cả gutter. Hai scrollbar dưới
/// đây chỉ đổi `viewStartSeconds` (ngang) và `verticalScrollOffset` (dọc) — không bao
/// giờ đổi `pixelsPerSecond`, tức không biến scroll thành zoom.
extension TimelineView {

    static let scrollbarThickness: CGFloat = 9
    /// Khoảng hở nhỏ để knob không dính sát mép view.
    static let scrollbarInset: CGFloat = 2

    enum ScrollbarPart {
        case horizontalThumb
        case horizontalTrack
        case verticalThumb
        case verticalTrack
    }

    // MARK: - Hình học

    /// Vùng track ngang (dưới đáy timeline, chỉ phần nội dung — không đè gutter/ruler).
    var horizontalTrackRect: CGRect {
        CGRect(
            x: Self.gutterWidth,
            y: bounds.height - Self.scrollbarThickness,
            width: max(1, contentWidth - Self.scrollbarThickness),
            height: Self.scrollbarThickness
        )
    }

    /// Vùng track dọc (mép phải, dưới ruler, trên scrollbar ngang).
    var verticalTrackRect: CGRect {
        CGRect(
            x: bounds.width - Self.scrollbarThickness,
            y: Self.rulerHeight,
            width: Self.scrollbarThickness,
            height: max(1, bounds.height - Self.rulerHeight - Self.scrollbarThickness)
        )
    }

    /// Tổng thời lượng cuộn được (giây). Không nhỏ hơn viewport để knob không tràn.
    var scrollableSeconds: CGFloat {
        let visible = Double(contentWidth) / Double(max(pixelsPerSecond, 0.001))
        let total = max(visible, Double(totalContentSeconds))
        return CGFloat(total)
    }

    /// Điểm cuối nội dung (giây) mà timeline đang biểu diễn.
    ///
    /// Lấy từ dữ liệu Bài (cue + audio) và luôn tối thiểu bằng khung nhìn hiện tại,
    /// nên nội dung ngắn vẫn có scrollbar "đầy" thay vì knob méo.
    var totalContentSeconds: Double {
        guard let folder else { return 180 }
        let fpsValue = Double(fps.value)
        var endSeconds = 180.0
        for clip in folder.audioClips {
            endSeconds = max(endSeconds, clip.timelineEnd)
        }
        for cue in folder.flattenedCues() {
            endSeconds = max(endSeconds, Double(cue.placement.endFrame) / fpsValue)
        }
        return endSeconds
    }

    /// Rect knob ngang trong track.
    var horizontalThumbRect: CGRect {
        let track = horizontalTrackRect
        let visible = CGFloat(Double(contentWidth) / Double(max(pixelsPerSecond, 0.001)))
        let total = max(visible, scrollableSeconds)
        let ratio = min(1, max(0.06, visible / total))
        let thumbWidth = max(24, (track.width - Self.scrollbarInset * 2) * ratio)
        let travel = max(0, track.width - Self.scrollbarInset * 2 - thumbWidth)
        let maxStart = max(0.001, Double(total - visible))
        let progress = min(1, max(0, Double(viewStartSeconds) / maxStart))
        return CGRect(
            x: track.minX + Self.scrollbarInset + travel * CGFloat(progress),
            y: track.midY - 2.5,
            width: thumbWidth,
            height: 5
        )
    }

    /// Rect knob dọc trong track.
    var verticalThumbRect: CGRect {
        let track = verticalTrackRect
        let content = max(1, lanesContentHeight)
        let viewport = lanesViewportHeight
        let ratio = min(1, max(0.08, viewport / content))
        let thumbHeight = max(24, (track.height - Self.scrollbarInset * 2) * ratio)
        let travel = max(0, track.height - Self.scrollbarInset * 2 - thumbHeight)
        let limit = max(0.001, content - viewport)
        let progress = min(1, max(0, verticalScrollOffset / limit))
        return CGRect(
            x: track.midX - 2.5,
            y: track.minY + Self.scrollbarInset + travel * progress,
            width: 5,
            height: thumbHeight
        )
    }

    // MARK: - Vẽ

    func drawScrollbars(context: CGContext) {
        guard folder != nil else { return }

        let track = NSColor(Theme.line).withAlphaComponent(0.35).cgColor
        let thumb = NSColor(Theme.dim).withAlphaComponent(0.75).cgColor

        let hTrack = horizontalTrackRect
        context.setFillColor(track)
        context.fill(CGRect(x: hTrack.minX, y: hTrack.midY - 1, width: hTrack.width, height: 2))
        context.setFillColor(thumb)
        let hThumb = horizontalThumbRect
        context.fill(rounded(hThumb))

        let vTrack = verticalTrackRect
        context.setFillColor(track)
        context.fill(CGRect(x: vTrack.midX - 1, y: vTrack.minY, width: 2, height: vTrack.height))
        context.setFillColor(thumb)
        context.fill(rounded(verticalThumbRect))
    }

    private func rounded(_ rect: CGRect) -> CGRect { rect.insetBy(dx: 0, dy: 0) }

    // MARK: - Tương tác

    /// Phần scrollbar dưới con trỏ, hoặc nil.
    func scrollbarPart(at point: CGPoint) -> ScrollbarPart? {
        guard folder != nil else { return nil }
        if horizontalThumbRect.contains(point) { return .horizontalThumb }
        if horizontalTrackRect.contains(point) { return .horizontalTrack }
        if verticalThumbRect.contains(point) { return .verticalThumb }
        if verticalTrackRect.contains(point) { return .verticalTrack }
        return nil
    }

    /// Kéo knob: dịch chuyển viewport theo tỉ lệ quãng đường, KHÔNG đổi zoom.
    func dragScrollbar(_ part: ScrollbarPart, to point: CGPoint) {
        guard let start = scrollbarDragStart else { return }

        switch part {
        case .horizontalThumb:
            let track = horizontalTrackRect
            let thumb = horizontalThumbRect
            let travel = max(1, track.width - Self.scrollbarInset * 2 - thumb.width)
            let deltaX = point.x - start.point.x
            let visible = CGFloat(Double(contentWidth) / Double(max(pixelsPerSecond, 0.001)))
            let total = max(visible, scrollableSeconds)
            let secondsPerPoint = Double(max(0.001, total - visible)) / Double(travel)
            let newStart = max(0, Double(start.viewStart) + Double(deltaX) * secondsPerPoint)
            setViewStartFromScrollbar(newStart)

        case .horizontalTrack:
            // Click trên track: nhảy tới vị trí tương ứng (page jump kiểu scrollbar).
            let track = horizontalTrackRect
            let thumb = horizontalThumbRect
            let travel = max(1, track.width - Self.scrollbarInset * 2 - thumb.width)
            let fraction = Double(min(max(0, point.x - track.minX - Self.scrollbarInset - thumb.width / 2), travel)) / Double(travel)
            let visible = CGFloat(Double(contentWidth) / Double(max(pixelsPerSecond, 0.001)))
            let total = max(visible, scrollableSeconds)
            setViewStartFromScrollbar(fraction * Double(max(0, total - visible)))

        case .verticalThumb:
            let track = verticalTrackRect
            let thumb = verticalThumbRect
            let travel = max(1, track.height - Self.scrollbarInset * 2 - thumb.height)
            let deltaY = point.y - start.point.y
            let limit = max(0, lanesContentHeight - lanesViewportHeight)
            let pointsPerPoint = limit / travel
            setVerticalOffset(start.vertical + deltaY * pointsPerPoint)

        case .verticalTrack:
            let track = verticalTrackRect
            let thumb = verticalThumbRect
            let travel = max(1, track.height - Self.scrollbarInset * 2 - thumb.height)
            let fraction = min(max(0, point.y - track.minY - Self.scrollbarInset - thumb.height / 2), travel) / travel
            let limit = max(0, lanesContentHeight - lanesViewportHeight)
            setVerticalOffset(fraction * limit)
        }
    }

    /// Áp vị trí cuộn ngang và báo model (một nguồn sự thật cho viewport).
    func setViewStartFromScrollbar(_ seconds: Double) {
        let visible = Double(contentWidth) / Double(max(pixelsPerSecond, 0.001))
        let maxStart = max(0, Double(scrollableSeconds) - visible)
        let clamped = min(max(0, seconds), maxStart)
        viewStartSeconds = CGFloat(clamped)
        onViewportChange?(clamped, Double(pixelsPerSecond))
        needsDisplay = true
    }
}

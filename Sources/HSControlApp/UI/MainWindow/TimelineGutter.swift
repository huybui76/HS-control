import AppKit
import HSControlCore

/// Vẽ gutter (cột trái timeline) và hai nút khoá/xoá của từng lane.
///
/// Tách khỏi TimelineDraw để mỗi file chỉ một trách nhiệm: file kia vẽ nội dung,
/// file này vẽ cột điều khiển lane.
extension TimelineView {

    func drawGutter(context: CGContext) {
        context.setFillColor(NSColor(Theme.panel).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: Self.gutterWidth, height: bounds.height))

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor(Theme.dim)
        ]
        for row in rows {
            let color: NSColor
            switch row.lane.kind {
            case .video: color = NSColor(Theme.blue)
            case .audio: color = NSColor(Theme.green)
            case .record: color = NSColor(Theme.accent)
            }
            context.setFillColor(color.withAlphaComponent(0.9).cgColor)
            context.fill(CGRect(x: 10, y: row.y + row.height / 2 - 6, width: 3, height: 12))

            let labelColor = row.lane.isLocked ? NSColor(Theme.yellow) : NSColor(Theme.dim)
            (row.lane.name as NSString).draw(
                at: CGPoint(x: 19, y: row.y + row.height / 2 - 6),
                withAttributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .semibold),
                    .foregroundColor: labelColor
                ]
            )
            _ = attributes

            drawLockButton(context: context, row: row)
            drawDeleteButton(context: context, row: row)
        }

        context.setStrokeColor(NSColor(Theme.line).cgColor)
        context.setLineWidth(1)
        context.move(to: CGPoint(x: Self.gutterWidth, y: 0))
        context.addLine(to: CGPoint(x: Self.gutterWidth, y: bounds.height))
        context.strokePath()
    }

    // MARK: - Nút trong gutter

    /// Kích thước nút ~15pt, đặt sát mép phải gutter.
    static let gutterButtonSize: CGFloat = 17

    static func lockButtonRect(row: TimelineRow) -> CGRect {
        CGRect(
            x: Self.gutterWidth - 48,
            y: row.y + row.height / 2 - gutterButtonSize / 2,
            width: gutterButtonSize,
            height: gutterButtonSize
        )
    }

    static func deleteButtonRect(row: TimelineRow) -> CGRect {
        CGRect(
            x: Self.gutterWidth - 26,
            y: row.y + row.height / 2 - gutterButtonSize / 2,
            width: gutterButtonSize,
            height: gutterButtonSize
        )
    }

    private func drawLockButton(context: CGContext, row: TimelineRow) {
        let rect = Self.lockButtonRect(row: row)
        if row.lane.isLocked {
            context.setFillColor(NSColor(Theme.yellow).withAlphaComponent(0.16).cgColor)
            context.fill(rect)
        }
        let color = row.lane.isLocked ? NSColor(Theme.yellow) : NSColor(Theme.dim).withAlphaComponent(0.55)
        drawGlyph(context: context, rect: rect, locked: row.lane.isLocked,
                  unlocked: false, color: color)
    }

    private func drawDeleteButton(context: CGContext, row: TimelineRow) {
        let rect = Self.deleteButtonRect(row: row)
        let canDelete = folder.map { $0.canRemoveLane(id: row.lane.id) } ?? false
        let color = canDelete
            ? NSColor(Theme.dim).withAlphaComponent(0.55)
            : NSColor(Theme.dim).withAlphaComponent(0.2)
        drawGlyph(context: context, rect: rect, locked: false, unlocked: true, color: color)
    }

    /// Vẽ ổ khoá hoặc dấu thùng rác bằng path, để không phụ thuộc SF Symbol.
    private func drawGlyph(context: CGContext, rect: CGRect, locked: Bool,
                           unlocked: Bool, color: NSColor) {
        context.saveGState()
        context.setStrokeColor(color.cgColor)
        context.setFillColor(color.cgColor)
        context.setLineWidth(1.1)

        if unlocked {
            // Thùng rác tối giản: thân + nắp.
            let body = CGRect(x: rect.midX - 3.5, y: rect.midY - 3, width: 7, height: 8)
            context.stroke(body)
            context.move(to: CGPoint(x: rect.midX - 5, y: rect.midY + 3))
            context.addLine(to: CGPoint(x: rect.midX + 5, y: rect.midY + 3))
            context.strokePath()
            context.move(to: CGPoint(x: rect.midX - 1.8, y: rect.midY + 5))
            context.addLine(to: CGPoint(x: rect.midX + 1.8, y: rect.midY + 5))
            context.strokePath()
        } else {
            // Ổ khoá: thân chữ nhật + quai cung.
            let body = CGRect(x: rect.midX - 4, y: rect.midY - 4, width: 8, height: 7)
            if locked { context.fill(body) } else { context.stroke(body) }
            context.addArc(center: CGPoint(x: rect.midX, y: rect.midY - 4),
                           radius: 3, startAngle: .pi, endAngle: 0, clockwise: false)
            context.strokePath()
        }
        context.restoreGState()
    }
}

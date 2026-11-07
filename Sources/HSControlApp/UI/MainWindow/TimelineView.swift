import AppKit
import SwiftUI
import QuartzCore
import HSControlCore

/// Timeline vẽ bằng Core Graphics trên NSView (KHÔNG dùng SwiftUI Canvas làm timeline chính).
///
/// Kiến trúc hiệu năng:
/// - Nội dung (cue, clip, waveform, ruler) chỉ redraw khi data/zoom/scroll đổi.
/// - Playhead là một CALayer riêng, cập nhật 60 Hz, không kéo theo redraw nội dung.
/// - Chỉ vẽ những gì nằm trong viewport (5000 cue vẫn mượt).
final class TimelineView: NSView {

    // MARK: - Layout

    static let gutterWidth: CGFloat = 108
    static let rulerHeight: CGFloat = 26
    static let audioRowFactor: CGFloat = 1.6
    static let minPixelsPerSecond: CGFloat = 0.5
    static let maxPixelsPerSecond: CGFloat = 800

    struct TimelineRow {
        var lane: Lane
        var y: CGFloat
        var height: CGFloat
    }

    // MARK: - Data (set từ coordinator)

    var folder: Folder?
    var songLookup: [UUID: Song] = [:]
    var peaks: [UUID: [PeakLevel]] = [:]
    var selectedCueIDs: Set<UUID> = []
    var selectedClipID: UUID?
    var fps: FPS = .default
    var playheadFrame: Double = 0
    var pixelsPerSecond: CGFloat = 5
    var viewStartSeconds: CGFloat = 0
    var rowHeight: CGFloat = 46
    var tool: AppModel.TimelineTool = .select
    var followPlayhead = false

    var onSelectCue: ((UUID, Bool) -> Void)?
    /// Gọi MỘT lần khi bắt đầu kéo — tầng model ghi undo snapshot duy nhất cho cả thao tác kéo.
    var onBeginDrag: ((String) -> Void)?
    /// Gọi khi kết thúc kéo.
    var onEndDrag: (() -> Void)?
    var onSelectClip: ((UUID) -> Void)?
    var onClearSelection: (() -> Void)?
    var onSeek: ((Double) -> Void)?
    var onMoveCue: ((UUID, Int) -> Void)?
    /// Dời toàn bộ cue đang chọn thêm `deltaFrames`.
    var onMoveSelectedCues: ((Int) -> Void)?
    var onMoveClip: ((UUID, Double) -> Void)?
    var onTrimClip: ((UUID, Double?, Double?) -> Void)?
    var onCutAtFrame: ((Int) -> Void)?
    var onDropSongs: (([UUID], Double, UUID) -> Void)?
    /// Báo model khi user cuộn/zoom trong view — giữ một nguồn sự thật cho viewport.
    var onViewportChange: ((Double, Double) -> Void)?
    /// Bấm icon khoá trong gutter.
    var onToggleLaneLock: ((UUID) -> Void)?
    /// Bấm icon xoá trong gutter (model hỏi xác nhận).
    var onRequestRemoveLane: ((UUID) -> Void)?
    /// Tạo cue trống tại đúng frame dưới con trỏ.
    var onCreateEmptyCue: ((Int, String) -> Void)?
    /// Hành động từ menu ngữ cảnh.
    var onContextAction: ((TimelineContextAction) -> Void)?

    enum TimelineContextAction {
        case copy, cut, paste, duplicate, delete
    }

    // MARK: - Layers

    let contentLayer = CALayer()
    let playheadLayer = CALayer()
    private var lastDrawnSize: CGSize = .zero
    var rows: [TimelineRow] = []
    private var dragState: DragState?
    private var trackingArea: NSTrackingArea?

    private enum DragState {
        case playhead
        case cue(id: UUID, startFrame: Int, startX: CGFloat)
        case clipMove(id: UUID, startTimeline: Double, startX: CGFloat)
        case clipTrimStart(id: UUID, startSourceStart: Double, startX: CGFloat)
        case clipTrimEnd(id: UUID, startSourceEnd: Double, startX: CGFloat)
    }

    // Gốc toạ độ trên-trái để ruler/row tính từ trên xuống.
    override var isFlipped: Bool { true }

    // MARK: - Init

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(Theme.bg).cgColor
        layer?.masksToBounds = true
        layer?.isGeometryFlipped = true

        contentLayer.frame = bounds
        contentLayer.contentsScale = window?.backingScaleFactor ?? 2
        contentLayer.drawsAsynchronously = true
        layer?.addSublayer(contentLayer)

        playheadLayer.backgroundColor = NSColor(Theme.accent).cgColor
        playheadLayer.zPosition = 10
        layer?.addSublayer(playheadLayer)

        registerForDraggedTypes([.fileURL])
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        contentLayer.contentsScale = window?.backingScaleFactor ?? 2
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        contentLayer.frame = bounds
        if bounds.size != lastDrawnSize {
            lastDrawnSize = bounds.size
            needsDisplay = true
        }
        updatePlayheadLayer()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    // MARK: - Toạ độ

    var contentWidth: CGFloat { max(1, bounds.width - Self.gutterWidth) }

    func x(forFrame frame: Double) -> CGFloat {
        let seconds = CGFloat(frame / fps.value)
        return Self.gutterWidth + (seconds - viewStartSeconds) * pixelsPerSecond
    }

    func frame(forX x: CGFloat) -> Double {
        let seconds = Double((x - Self.gutterWidth) / pixelsPerSecond) + Double(viewStartSeconds)
        return max(0, seconds * fps.value)
    }

    func seconds(forX x: CGFloat) -> Double {
        max(0, Double((x - Self.gutterWidth) / pixelsPerSecond) + Double(viewStartSeconds))
    }

    // MARK: - Rows

    func rebuildRows() {
        guard let folder else {
            rows = []
            return
        }
        var result: [TimelineRow] = []
        var y = Self.rulerHeight
        for lane in folder.lanes {
            let height = lane.kind == .audio ? rowHeight * Self.audioRowFactor : rowHeight
            result.append(TimelineRow(lane: lane, y: y, height: height))
            y += height
        }
        rows = result
    }

    var totalRowsHeight: CGFloat {
        rows.reduce(0) { $0 + $1.height } + Self.rulerHeight
    }

    func row(forLaneName name: String) -> TimelineRow? {
        rows.first { $0.lane.name == name }
    }

    func row(forLaneID id: UUID) -> TimelineRow? {
        rows.first { $0.lane.id == id }
    }

    // MARK: - Playhead

    func setPlayhead(frame: Double) {
        playheadFrame = frame
        updatePlayheadLayer()
    }

    func updatePlayheadLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let x = x(forFrame: playheadFrame)
        let visible = x >= Self.gutterWidth - 1 && x <= bounds.width + 1
        playheadLayer.isHidden = !visible
        if visible {
            playheadLayer.frame = CGRect(x: x - 0.75, y: 0, width: 1.5, height: bounds.height)
        }
        CATransaction.commit()
    }

    // MARK: - Draw entry

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setFillColor(NSColor(Theme.bg).cgColor)
        context.fill(bounds)

        guard let folder else {
            drawEmptyState(context: context)
            return
        }
        if rows.isEmpty { rebuildRows() }

        drawRows(context: context)
        drawRuler(context: context)
        drawAudioClips(context: context, folder: folder)
        drawCues(context: context, folder: folder)
        drawGutter(context: context)
        updatePlayheadLayer()
    }

    // MARK: - Mouse

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)

        if event.clickCount == 2, point.y < Self.rulerHeight {
            onSeek?(frame(forX: point.x))
            return
        }
        if point.y < Self.rulerHeight {
            dragState = .playhead
            onSeek?(frame(forX: point.x))
            return
        }
        if point.x < Self.gutterWidth {
            for row in rows {
                if Self.lockButtonRect(row: row).contains(point) {
                    onToggleLaneLock?(row.lane.id)
                    return
                }
                if Self.deleteButtonRect(row: row).contains(point) {
                    onRequestRemoveLane?(row.lane.id)
                    return
                }
            }
            return
        }

        if let hit = hitClip(at: point) {
            if tool == .select {
                let localX = point.x - hit.rect.minX
                if localX <= 5 {
                    dragState = .clipTrimStart(id: hit.clip.id, startSourceStart: hit.clip.sourceStart, startX: point.x)
                    onBeginDrag?(Loc.t("undo.trimClip"))
                } else if hit.rect.maxX - point.x <= 5 {
                    dragState = .clipTrimEnd(id: hit.clip.id, startSourceEnd: hit.clip.sourceEnd, startX: point.x)
                    onBeginDrag?(Loc.t("undo.trimClip"))
                } else {
                    dragState = .clipMove(id: hit.clip.id, startTimeline: hit.clip.timelineStart, startX: point.x)
                    onBeginDrag?(Loc.t("undo.moveClip"))
                }
                onSelectClip?(hit.clip.id)
            } else {
                onCutAtFrame?(Int(frame(forX: point.x).rounded()))
            }
            return
        }

        if let cueID = hitCue(at: point) {
            if tool == .quickCut {
                onCutAtFrame?(Int(frame(forX: point.x).rounded()))
                return
            }
            let additive = event.modifierFlags.contains(.command) || event.modifierFlags.contains(.shift)
            onSelectCue?(cueID, additive)
            if let placement = folder?.placements.first(where: { $0.id == cueID }) {
                dragState = .cue(id: cueID, startFrame: placement.frame, startX: point.x)
                onBeginDrag?(Loc.t("undo.moveCue"))
            }
            return
        }

        onClearSelection?()
        dragState = .playhead
        onSeek?(frame(forX: point.x))
    }

    override func rightMouseDown(with event: NSEvent) {
        handleRightClick(event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let state = dragState else { return }
        let point = convert(event.locationInWindow, from: nil)

        switch state {
        case .playhead:
            onSeek?(frame(forX: point.x))

        case .cue(let id, let startFrame, let startX):
            let deltaSeconds = Double((point.x - startX) / pixelsPerSecond)
            let deltaFrames = Int((deltaSeconds * Double(fps.value)).rounded())
            if selectedCueIDs.count > 1 {
                // Kéo nhóm: chỉ gửi delta, model tự áp cho mọi cue đang chọn.
                onMoveSelectedCues?(deltaFrames)
            } else {
                onMoveCue?(id, max(0, startFrame + deltaFrames))
            }

        case .clipMove(let id, let startTimeline, let startX):
            let deltaSeconds = Double((point.x - startX) / pixelsPerSecond)
            onMoveClip?(id, max(0, startTimeline + deltaSeconds))

        case .clipTrimStart(let id, let startSourceStart, let startX):
            let deltaSeconds = Double((point.x - startX) / pixelsPerSecond)
            onTrimClip?(id, max(0, startSourceStart + deltaSeconds), nil)

        case .clipTrimEnd(let id, let startSourceEnd, let startX):
            let deltaSeconds = Double((point.x - startX) / pixelsPerSecond)
            onTrimClip?(id, nil, max(0, startSourceEnd + deltaSeconds))
        }
    }

    override func mouseUp(with event: NSEvent) {
        if dragState != nil { onEndDrag?() }
        dragState = nil
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let hit = hitClip(at: point) else {
            NSCursor.arrow.set()
            return
        }
        if point.x - hit.rect.minX <= 5 || hit.rect.maxX - point.x <= 5 {
            NSCursor.resizeLeftRight.set()
        } else {
            NSCursor.openHand.set()
        }
    }

    func hitClip(at point: CGPoint) -> (clip: AudioClip, rect: CGRect)? {
        guard let folder else { return nil }
        for clip in folder.audioClips {
            guard let row = row(forLaneID: clip.laneID), row.lane.kind == .audio else { continue }
            let x = x(forFrame: clip.timelineStart * fps.value)
            let width = CGFloat(clip.duration) * pixelsPerSecond
            let rect = CGRect(x: x, y: row.y + 3, width: width, height: row.height - 6)
            if rect.contains(point) { return (clip, rect) }
        }
        return nil
    }

    /// Tên lane dưới một điểm.
    func laneName(at point: CGPoint) -> String? {
        rows.first { point.y >= $0.y && point.y < $0.y + $0.height }?.lane.name
    }

    func hitCue(at point: CGPoint) -> UUID? {
        guard let folder else { return nil }
        for cue in folder.flattenedCues().reversed() {
            guard let row = row(forLaneName: cue.placement.laneName) else { continue }
            let cueFrame = Double(cue.placement.frame)
            let x = x(forFrame: cueFrame)
            let width = cue.placement.durationFrames > 0
                ? max(3, CGFloat(cue.placement.durationFrames) / CGFloat(fps.value) * pixelsPerSecond)
                : 4
            let rect = CGRect(x: x, y: row.y + 5, width: max(4, width), height: row.height - 10)
            if rect.contains(point) { return cue.placement.id }
        }
        return nil
    }

    // MARK: - Scroll / zoom

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command) {
            let factor = 1 + Double(event.scrollingDeltaY) * 0.01
            pixelsPerSecond = min(Self.maxPixelsPerSecond, max(Self.minPixelsPerSecond, pixelsPerSecond * CGFloat(factor)))
            onViewportChange?(Double(viewStartSeconds), Double(pixelsPerSecond))
            needsDisplay = true
            return
        }
        let horizontal = event.modifierFlags.contains(.shift)
            || abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        let delta = Double(horizontal ? event.scrollingDeltaX : event.scrollingDeltaY) / Double(pixelsPerSecond)
        viewStartSeconds = CGFloat(max(0, Double(viewStartSeconds) - delta))
        onViewportChange?(Double(viewStartSeconds), Double(pixelsPerSecond))
        needsDisplay = true
    }

    override func magnify(with event: NSEvent) {
        let factor = 1 + Double(event.magnification)
        pixelsPerSecond = min(Self.maxPixelsPerSecond, max(Self.minPixelsPerSecond, pixelsPerSecond * CGFloat(factor)))
        onViewportChange?(Double(viewStartSeconds), Double(pixelsPerSecond))
        needsDisplay = true
    }

    // MARK: - Drag & drop

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] else { return false }

        let point = convert(sender.draggingLocation, from: nil)
        let seconds = seconds(forX: point.x)
        let laneID = rows.first { point.y >= $0.y && point.y < $0.y + $0.height }?.lane.id
        guard let laneID, row(forLaneID: laneID)?.lane.kind == .audio else { return false }

        let songIDs = urls.compactMap { url -> UUID? in
            songLookup.first { $0.value.name == url.lastPathComponent }?.key
        }
        guard !songIDs.isEmpty else { return false }
        onDropSongs?(songIDs, seconds, laneID)
        return true
    }
}

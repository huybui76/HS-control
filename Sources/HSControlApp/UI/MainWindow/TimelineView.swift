import AppKit
import SwiftUI
import QuartzCore
import UniformTypeIdentifiers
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
    /// Lệch cuộn dọc của vùng lane (pixel nội dung). Ruler luôn ghim ở đỉnh.
    var verticalScrollOffset: CGFloat = 0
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
    /// Dời toàn bộ cue đang chọn thêm `deltaFrames`.
    var onMoveSelectedCues: ((Int) -> Void)?
    var onMoveClip: ((UUID, Double) -> Void)?
    var onTrimClip: ((UUID, Double?, Double?) -> Void)?
    var onCutAtFrame: ((Int) -> Void)?
    var onDropSongs: (([UUID], Double, UUID) -> Void)?
    /// Thả một template cue vào V lane -> tạo instance 3 giây.
    var onDropCueTemplate: ((UUID, Int, String) -> Void)?
    /// Thả một Song (UUID) vào A lane đang tồn tại.
    var onDropSongID: ((UUID, Double, UUID) -> Void)?
    /// Báo model khi user cuộn/zoom trong view — giữ một nguồn sự thật cho viewport.
    var onViewportChange: ((Double, Double) -> Void)?
    /// Báo model khi cuộn dọc (pixel nội dung).
    var onVerticalOffsetChange: ((Double) -> Void)?
    /// Resize một mép cue tới frame tuyệt đối.
    var onResizeCue: ((UUID, AppModel.CueResizeEdge, Int) -> Void)?
    /// Move cue tới frame + lane (nil = giữ lane) trong lúc kéo.
    var onMoveCueTo: ((UUID, Int, String?) -> Void)?
    /// Double-click cue -> đổi tên inline trong danh sách Bài.
    var onRequestRenameCue: ((UUID) -> Void)?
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
    private var _currentDragPayload: String?
    private var _currentDragHasFiles = false
    var scrollbarDragStart: (point: CGPoint, viewStart: CGFloat, vertical: CGFloat)?

    private enum DragState {
        case playhead
        case scrollbar(ScrollbarPart)
        /// `grabOffsetFrames`: hiệu frame giữa con trỏ và start của cue lúc bấm.
        /// Dùng offset TUYỆT ĐỐI (không phải delta từ startX) để auto-scroll không
        /// làm cue nhảy khi viewport dịch trong lúc kéo.
        case cueMove(id: UUID, startFrame: Int, grabOffsetFrames: Int)
        case cueResize(id: UUID, edge: AppModel.CueResizeEdge)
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

        registerForDraggedTypes([.fileURL, Self.timelineItemDragType])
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

    /// Loại pasteboard nội bộ để kéo cue template / song từ panel trái vào timeline.
    ///
    /// Payload là chuỗi "cue:<uuid>" hoặc "song:<uuid>". Dùng chuỗi thay vì object
    /// phức tạp để không phải thêm Codable trung gian cho pasteboard.
    static let timelineItemDragType = TimelineDragItem.pasteboardType

    static func cuePayload(_ id: UUID) -> String { "cue:\(id.uuidString)" }
    static func songPayload(_ id: UUID) -> String { "song:\(id.uuidString)" }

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
        // Kẹp lại offset: xoá lane có thể làm offset cũ vượt quá nội dung mới.
        let limit = max(0, lanesContentHeight - lanesViewportHeight)
        if verticalScrollOffset > limit { verticalScrollOffset = limit }
        var result: [TimelineRow] = []
        var y = Self.rulerHeight - verticalScrollOffset
        for lane in folder.lanes {
            let height = lane.kind == .audio ? rowHeight * Self.audioRowFactor : rowHeight
            result.append(TimelineRow(lane: lane, y: y, height: height))
            y += height
        }
        rows = result
    }

    /// Tổng chiều cao nội dung lane (KHÔNG gồm ruler) — dùng cho scrollbar dọc.
    var lanesContentHeight: CGFloat {
        guard let folder else { return 0 }
        return folder.lanes.reduce(0) { sum, lane in
            sum + (lane.kind == .audio ? rowHeight * Self.audioRowFactor : rowHeight)
        }
    }

    /// Chiều cao vùng nhìn dành cho lane (đã trừ ruler ghim).
    var lanesViewportHeight: CGFloat { max(1, bounds.height - Self.rulerHeight) }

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

        // Lane bị cắt theo vùng nhìn: cuộn dọc chỉ đổi vùng nhìn, không đổi dữ liệu lane.
        context.saveGState()
        context.clip(to: CGRect(
            x: 0,
            y: Self.rulerHeight,
            width: bounds.width,
            height: max(0, bounds.height - Self.rulerHeight)
        ))
        drawRows(context: context)
        context.restoreGState()

        // Ruler vẽ SAU rows để nền ruler che lane trôi lên khi cuộn dọc,
        // nhưng TRƯỚC cue/clip để nội dung không bị grid line đè (giữ thứ tự cũ).
        drawRuler(context: context)

        context.saveGState()
        context.clip(to: CGRect(
            x: 0,
            y: Self.rulerHeight,
            width: bounds.width,
            height: max(0, bounds.height - Self.rulerHeight)
        ))
        drawAudioClips(context: context, folder: folder)
        drawCues(context: context, folder: folder)
        context.restoreGState()

        // Gutter cuộn cùng lane nên cũng phải cắt (tránh tràn vào ruler).
        context.saveGState()
        context.clip(to: CGRect(
            x: 0,
            y: Self.rulerHeight,
            width: Self.gutterWidth,
            height: max(0, bounds.height - Self.rulerHeight)
        ))
        drawGutter(context: context)
        context.restoreGState()
        drawScrollbars(context: context)
        updatePlayheadLayer()
    }

    // MARK: - Mouse

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)

        // Scrollbar là lớp điều khiển RIÊNG: kéo knob chỉ đổi viewport, không đổi zoom.
        if let part = scrollbarPart(at: point) {
            dragState = .scrollbar(part)
            scrollbarDragStart = (point, viewStartSeconds, verticalScrollOffset)
            return
        }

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

        if let hit = hitCueRect(at: point) {
            let cueID = hit.placement.id
            if tool == .quickCut {
                onCutAtFrame?(Int(frame(forX: point.x).rounded()))
                return
            }
            let additive = event.modifierFlags.contains(.command) || event.modifierFlags.contains(.shift)
            onSelectCue?(cueID, additive)

            if event.clickCount == 2 {
                onRequestRenameCue?(hit.definition.id)
                return
            }

            switch Self.cueZone(at: point, rect: hit.rect) {
            case .resizeStart:
                dragState = .cueResize(id: cueID, edge: .start)
                onBeginDrag?(Loc.t("undo.editCue"))
            case .resizeEnd:
                dragState = .cueResize(id: cueID, edge: .end)
                onBeginDrag?(Loc.t("undo.editCue"))
            case .move:
                let grabOffset = Int(frame(forX: point.x).rounded()) - hit.placement.frame
                dragState = .cueMove(id: cueID, startFrame: hit.placement.frame, grabOffsetFrames: grabOffset)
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

        // Auto-scroll khi kéo sát mép: chỉ đổi VIEWPORT, không đổi zoom.
        autoScrollForDrag(at: point)

        switch state {
        case .playhead:
            onSeek?(frame(forX: point.x))

        case .scrollbar(let part):
            dragScrollbar(part, to: point)

        case .cueMove(let id, let startFrame, let grabOffsetFrames):
            // X -> frame tuyệt đối từ cùng hàm frame(forX:) dùng cho mọi thao tác khác,
            // nên kết quả không phụ thuộc zoom và vẫn đúng khi auto-scroll.
            // Y -> V lane dưới con trỏ.
            let targetFrame = max(0, Int(frame(forX: point.x).rounded()) - grabOffsetFrames)
            if selectedCueIDs.count > 1 {
                onMoveSelectedCues?(targetFrame - startFrame)
            } else {
                let lane = videoLaneName(at: point) ?? laneName(at: point)
                onMoveCueTo?(id, targetFrame, lane)
            }

        case .cueResize(let id, let edge):
            onResizeCue?(id, edge, Int(frame(forX: point.x).rounded()))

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
        if case .scrollbar = dragState {
            scrollbarDragStart = nil
            dragState = nil
            return
        }
        if dragState != nil { onEndDrag?() }
        dragState = nil
        scrollbarDragStart = nil
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        NSCursor.arrow.set()

        if let hit = hitCueRect(at: point) {
            switch Self.cueZone(at: point, rect: hit.rect) {
            case .resizeStart, .resizeEnd: NSCursor.resizeLeftRight.set()
            case .move: NSCursor.openHand.set()
            }
            return
        }
        guard let hit = hitClip(at: point) else { return }
        if point.x - hit.rect.minX <= 5 || hit.rect.maxX - point.x <= 5 {
            NSCursor.resizeLeftRight.set()
        } else {
            NSCursor.openHand.set()
        }
    }

    // MARK: - Vùng trên cue

    /// Ba vùng trên một cue: mép trái resize, giữa move, mép phải resize.
    enum CueZone {
        case resizeStart
        case move
        case resizeEnd
    }

    /// Bề rộng vùng mép (pt). Đủ rộng để bấm dễ, nhưng nếu cue quá hẹp thì hai vùng
    /// mép sẽ chồng nhau — quy tắc deterministic: mỗi mép chỉ được chiếm tối đa 1/3
    /// bề rộng cue, và khi cue ≤ 6pt thì mép trái thắng (xem `cueZone`).
    static let cueEdgeWidth: CGFloat = 6

    static func cueZone(at point: CGPoint, rect: CGRect) -> CueZone {
        // Cue cực hẹp: không thể phân ba -> luôn coi là move để không resize nhầm.
        guard rect.width >= cueEdgeWidth * 3 else { return .move }
        if point.x - rect.minX <= cueEdgeWidth { return .resizeStart }
        if rect.maxX - point.x <= cueEdgeWidth { return .resizeEnd }
        return .move
    }

    /// Rect hiển thị của cue + placement gốc (dùng cho hit test và resize/move).
    struct CueHit {
        var placement: CuePlacement
        var definition: CueDefinition
        var rect: CGRect
    }

    /// Rect của cue theo đúng công thức vẽ (rộng tối thiểu 4pt cho cue 0 duration).
    func cueRect(placement: CuePlacement, row: TimelineRow) -> CGRect {
        let x = x(forFrame: Double(placement.frame))
        let width = placement.durationFrames > 0
            ? max(3, CGFloat(placement.durationFrames) / CGFloat(fps.value) * pixelsPerSecond)
            : 4
        return CGRect(x: x, y: row.y + 5, width: max(3, width), height: row.height - 10)
    }

    func hitCueRect(at point: CGPoint) -> CueHit? {
        guard let folder else { return nil }
        for cue in folder.flattenedCues().reversed() {
            guard let row = row(forLaneName: cue.placement.laneName) else { continue }
            let rect = cueRect(placement: cue.placement, row: row)
            if rect.contains(point) {
                return CueHit(placement: cue.placement, definition: cue.definition, rect: rect)
            }
        }
        return nil
    }

    /// Tên V lane dưới con trỏ. nil nếu không phải V lane hoặc ngoài vùng lane.
    func videoLaneName(at point: CGPoint) -> String? {
        guard let row = rows.first(where: { point.y >= $0.y && point.y < $0.y + $0.height }) else { return nil }
        return row.lane.kind == .video ? row.lane.name : nil
    }

    /// Lane dưới con trỏ (bất kỳ loại nào).
    func audioLaneID(at point: CGPoint) -> UUID? {
        guard let row = rows.first(where: { point.y >= $0.y && point.y < $0.y + $0.height }) else { return nil }
        return row.lane.kind == .audio ? row.lane.id : nil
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
        hitCueRect(at: point)?.placement.id
    }

    // MARK: - Auto-scroll khi kéo

    /// Vùng mép (pt) kích hoạt auto-scroll, và tốc độ tối đa (pt mỗi lần kéo).
    static let autoScrollEdge: CGFloat = 28
    static let autoScrollMaxStep: CGFloat = 22

    /// Kéo gần mép trái/phải thì cuộn ngang; gần mép trên/dưới thì cuộn dọc.
    ///
    /// Không đổi `pixelsPerSecond` nên zoom giữ nguyên trong suốt thao tác kéo.
    func autoScrollForDrag(at point: CGPoint) {
        let edge = Self.autoScrollEdge

        // Ngang: chỉ tính trong vùng nội dung (bỏ gutter).
        if point.x > Self.gutterWidth {
            let right = bounds.width - Self.scrollbarThickness
            if point.x < Self.gutterWidth + edge {
                let intensity = (Self.gutterWidth + edge - point.x) / edge
                stepHorizontal(-Double(Self.autoScrollMaxStep * intensity))
            } else if point.x > right - edge {
                let intensity = (point.x - (right - edge)) / edge
                stepHorizontal(Double(Self.autoScrollMaxStep * intensity))
            }
        }

        // Dọc: chỉ tính trong vùng lane (bỏ ruler).
        if point.y > Self.rulerHeight {
            let bottom = bounds.height - Self.scrollbarThickness
            if point.y < Self.rulerHeight + edge {
                let intensity = (Self.rulerHeight + edge - point.y) / edge
                stepVertical(-Double(Self.autoScrollMaxStep * intensity))
            } else if point.y > bottom - edge {
                let intensity = (point.y - (bottom - edge)) / edge
                stepVertical(Double(Self.autoScrollMaxStep * intensity))
            }
        }
    }

    private func stepHorizontal(_ points: Double) {
        let seconds = points / Double(max(pixelsPerSecond, 0.001))
        setViewStartFromScrollbar(Double(viewStartSeconds) + seconds)
    }

    private func stepVertical(_ points: Double) {
        setVerticalOffset(verticalScrollOffset + CGFloat(points))
    }

    // MARK: - Scroll / zoom

    override func scrollWheel(with event: NSEvent) {
        // Option/Cmd + lăn = ZOOM (giữ nguyên hành vi đã PASS ở Phase 1).
        if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command) {
            let factor = 1 + Double(event.scrollingDeltaY) * 0.01
            pixelsPerSecond = min(Self.maxPixelsPerSecond, max(Self.minPixelsPerSecond, pixelsPerSecond * CGFloat(factor)))
            onViewportChange?(Double(viewStartSeconds), Double(pixelsPerSecond))
            needsDisplay = true
            return
        }

        // Lăn thường = CUỘN, không phải zoom: không chạm pixelsPerSecond.
        let horizontal = event.modifierFlags.contains(.shift)
            || abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        if horizontal {
            let deltaSeconds = Double(event.scrollingDeltaX) / Double(pixelsPerSecond)
            setViewStartFromScrollbar(Double(viewStartSeconds) - deltaSeconds)
        } else {
            setVerticalOffset(verticalScrollOffset - event.scrollingDeltaY)
        }
    }

    /// Đặt lệch cuộn dọc (pixel nội dung), kẹp theo chiều cao nội dung thực.
    func setVerticalOffset(_ offset: CGFloat) {
        let limit = max(0, lanesContentHeight - lanesViewportHeight)
        let clamped = min(max(0, offset), limit)
        guard clamped != verticalScrollOffset else { return }
        verticalScrollOffset = clamped
        rebuildRows()
        onVerticalOffsetChange?(Double(clamped))
        needsDisplay = true
    }

    override func magnify(with event: NSEvent) {
        let factor = 1 + Double(event.magnification)
        pixelsPerSecond = min(Self.maxPixelsPerSecond, max(Self.minPixelsPerSecond, pixelsPerSecond * CGFloat(factor)))
        onViewportChange?(Double(viewStartSeconds), Double(pixelsPerSecond))
        needsDisplay = true
    }

    // MARK: - Drag & drop

    /// Nguồn kéo từ panel trái gửi payload nội bộ; kéo file từ Finder gửi fileURL.
    private func dragPayload(_ sender: NSDraggingInfo) -> String? {
        Self.payload(in: sender.draggingPasteboard)
    }

    /// Đọc payload nội bộ. UTI riêng không conform `public.text`, nên đọc qua Data
    /// UTF-8 thay vì `string(forType:)` (hàm đó trả nil với UTI không phải text).
    static func payload(in pasteboard: NSPasteboard) -> String? {
        if let text = pasteboard.string(forType: timelineItemDragType), !text.isEmpty {
            return text
        }
        guard let data = pasteboard.data(forType: timelineItemDragType) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        cacheDragInfo(sender)
        return dropTarget(at: convert(sender.draggingLocation, from: nil)) != nil ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        cacheDragInfo(sender)
        // Chỉ báo copy khi điểm thả thật sự hợp lệ — tránh con trỏ "+" gây hiểu nhầm.
        return dropTarget(at: convert(sender.draggingLocation, from: nil)) != nil ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        _currentDragPayload = nil
        _currentDragHasFiles = false
        needsDisplay = true
    }

    private func cacheDragInfo(_ sender: NSDraggingInfo) {
        _currentDragPayload = Self.payload(in: sender.draggingPasteboard)
        _currentDragHasFiles = sender.draggingPasteboard.canReadObject(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        )
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let point = convert(sender.draggingLocation, from: nil)

        // 1) Kéo template cue / song từ panel trái.
        if dragPayload(sender) != nil {
            guard let target = dropTarget(at: point) else { return false }
            switch target {
            case .cue(let templateID, let frame, let laneName):
                onDropCueTemplate?(templateID, frame, laneName)
                return true
            case .song(let songID, let seconds, let laneID):
                onDropSongID?(songID, seconds, laneID)
                return true
            case .file:
                // Không có payload nội bộ -> nhánh URL bên dưới xử lý.
                break
            }
            return false
        }

        // 2) Kéo file audio từ Finder: khớp theo tên file trong Library.
        guard let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] else { return false }

        // Chỉ nhận A lane đang tồn tại — không tự tạo lane, không rơi sang V/R.
        guard let laneID = audioLaneID(at: point) else { return false }
        let seconds = seconds(forX: point.x)
        let songIDs = urls.compactMap { url -> UUID? in
            songLookup.first { $0.value.name == url.lastPathComponent }?.key
        }
        guard !songIDs.isEmpty else { return false }
        onDropSongs?(songIDs, seconds, laneID)
        return true
    }

    /// Đích thả hợp lệ tại một điểm, hoặc nil nếu thả sẽ bị từ chối.
    enum DropTarget {
        case cue(templateID: UUID, frame: Int, laneName: String)
        case song(songID: UUID, seconds: Double, laneID: UUID)
        /// File kéo từ Finder: chỉ cần biết A lane + mốc giây; danh tính file do URL quyết định.
        case file(seconds: Double, laneID: UUID)
    }

    func dropTarget(at point: CGPoint) -> DropTarget? {
        guard point.x >= Self.gutterWidth else { return nil }
        guard let row = rows.first(where: { point.y >= $0.y && point.y < $0.y + $0.height }) else { return nil }
        guard !row.lane.isLocked else { return nil }

        let frame = Int(self.frame(forX: point.x).rounded())

        // Cue template chỉ vào V lane đang tồn tại.
        if let payload = currentDragPayload, payload.hasPrefix("cue:") {
            guard row.lane.kind == .video,
                  let id = UUID(uuidString: String(payload.dropFirst(4))) else { return nil }
            return .cue(templateID: id, frame: frame, laneName: row.lane.name)
        }
        if let payload = currentDragPayload, payload.hasPrefix("song:") {
            guard row.lane.kind == .audio,
                  let id = UUID(uuidString: String(payload.dropFirst(5))) else { return nil }
            return .song(songID: id, seconds: seconds(forX: point.x), laneID: row.lane.id)
        }

        // Kéo file từ Finder: chỉ A lane.
        if !currentDragHasFiles { return nil }
        guard row.lane.kind == .audio else { return nil }
        return .file(seconds: seconds(forX: point.x), laneID: row.lane.id)
    }

    /// Payload đang kéo (đặt từ `draggingEntered`/`draggingUpdated`) để hit test biết đích.
    var currentDragPayload: String? {
        get { _currentDragPayload }
        set { _currentDragPayload = newValue }
    }
    var currentDragHasFiles: Bool {
        get { _currentDragHasFiles }
        set { _currentDragHasFiles = newValue }
    }
}

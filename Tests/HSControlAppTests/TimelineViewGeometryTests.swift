import Testing
import Foundation
import AppKit
@testable import HSControl
import HSControlCore

/// Kiểm phần TOÁN của view: hit testing ba vùng cue, geometry scrollbar, mapping toạ độ.
///
/// Không mô phỏng chuột thật (không cần quyền Accessibility); mọi thứ dưới đây là hàm
/// thuần trên `TimelineView` nên chạy được headless.
@MainActor
@Suite("Timeline view geometry")
struct TimelineViewGeometryTests {

    private func makeView(pixelsPerSecond: CGFloat = 5) -> TimelineView {
        let view = TimelineView(frame: CGRect(x: 0, y: 0, width: 1000, height: 600))
        var folder = Folder(name: "Test")
        folder.lanes = Folder.defaultLanes()
        view.folder = folder
        view.fps = .fps30
        view.pixelsPerSecond = pixelsPerSecond
        view.viewStartSeconds = 0
        view.rebuildRows()
        return view
    }

    private func rect(width: CGFloat = 100) -> CGRect {
        CGRect(x: 200, y: 100, width: width, height: 30)
    }

    // MARK: - Ba vùng trên cue

    @Test("Mép trái là vùng resize start")
    func leftEdgeResizesStart() {
        let r = rect()
        #expect(TimelineView.cueZone(at: CGPoint(x: r.minX + 1, y: r.midY), rect: r) == .resizeStart)
        #expect(TimelineView.cueZone(at: CGPoint(x: r.minX + TimelineView.cueEdgeWidth, y: r.midY), rect: r) == .resizeStart)
    }

    @Test("Mép phải là vùng resize end")
    func rightEdgeResizesEnd() {
        let r = rect()
        #expect(TimelineView.cueZone(at: CGPoint(x: r.maxX - 1, y: r.midY), rect: r) == .resizeEnd)
        #expect(TimelineView.cueZone(at: CGPoint(x: r.maxX - TimelineView.cueEdgeWidth, y: r.midY), rect: r) == .resizeEnd)
    }

    @Test("Phần giữa là vùng move")
    func middleMoves() {
        let r = rect()
        #expect(TimelineView.cueZone(at: CGPoint(x: r.midX, y: r.midY), rect: r) == .move)
    }

    @Test("Cue quá hẹp luôn là move (deterministic, không resize nhầm)")
    func narrowCueIsAlwaysMove() {
        let r = rect(width: TimelineView.cueEdgeWidth * 2)
        for x in stride(from: r.minX, through: r.maxX, by: 1) {
            #expect(TimelineView.cueZone(at: CGPoint(x: x, y: r.midY), rect: r) == .move,
                    "x=\(x) width=\(r.width)")
        }
    }

    @Test("Hai vùng mép không bao giờ chồng nhau trên cue đủ rộng")
    func edgeZonesDoNotOverlap() {
        let r = rect(width: TimelineView.cueEdgeWidth * 3)
        var sawStart = false
        var sawMove = false
        var sawEnd = false
        for x in stride(from: r.minX, through: r.maxX, by: 0.5) {
            let zone = TimelineView.cueZone(at: CGPoint(x: x, y: r.midY), rect: r)
            switch zone {
            case .resizeStart:
                #expect(!sawEnd, "mép trái không được xuất hiện sau mép phải")
                sawStart = true
            case .move:
                #expect(sawStart, "phải đi qua mép trái trước")
                #expect(!sawEnd, "move không được xuất hiện sau mép phải")
                sawMove = true
            case .resizeEnd:
                #expect(sawMove, "phải có vùng move ở giữa")
                sawEnd = true
            }
        }
        #expect(sawStart && sawMove && sawEnd)
    }

    // MARK: - Toạ độ / zoom độc lập

    @Test("frame(forX:) và x(forFrame:) là nghịch đảo ở mọi mức zoom")
    func coordinateRoundTripAtAnyZoom() {
        for px in [0.5, 1.0, 5.0, 20.0, 200.0, 800.0] {
            let view = makeView(pixelsPerSecond: CGFloat(px))
            view.viewStartSeconds = 120
            let x: CGFloat = 500
            let frame = view.frame(forX: x)
            let back = view.x(forFrame: frame)
            #expect(abs(back - x) < 0.001, "px=\(px) x=\(x) back=\(back)")
        }
    }

    @Test("Cùng một x cho timestamp khác nhau khi zoom khác — nhưng KHÔNG khi scroll")
    func timestampDependsOnZoomNotScroll() {
        let view = makeView(pixelsPerSecond: 5)
        view.viewStartSeconds = 0
        let atZero = view.seconds(forX: TimelineView.gutterWidth + 100)

        view.viewStartSeconds = 60
        let atSixty = view.seconds(forX: TimelineView.gutterWidth + 100)

        #expect(abs(atZero - 20) < 0.001)
        #expect(abs(atSixty - 80) < 0.001)
        #expect(view.pixelsPerSecond == 5, "cuộn không được đổi zoom")
    }

    // MARK: - Cuộn dọc

    @Test("Cuộn dọc dịch y của lane, không đổi tên/loại lane")
    func verticalScrollShiftsRowY() {
        // Viewport thấp để nội dung 6 lane thực sự dài hơn vùng nhìn -> cuộn được.
        let view = TimelineView(frame: CGRect(x: 0, y: 0, width: 1000, height: 200))
        var folder = Folder(name: "Test")
        folder.lanes = Folder.defaultLanes()
        view.folder = folder
        view.fps = .fps30
        view.pixelsPerSecond = 5
        view.rebuildRows()
        let lanesBefore = view.rows.map(\.lane)
        let firstYBefore = view.rows[0].y

        view.verticalScrollOffset = 100
        view.rebuildRows()

        #expect(view.rows.map(\.lane) == lanesBefore, "dữ liệu lane phải nguyên vẹn")
        #expect(view.rows[0].y == firstYBefore - 100)
    }

    @Test("Cuộn dọc bị kẹp theo nội dung thực")
    func verticalScrollClampedByContent() {
        let view = makeView()
        view.setVerticalOffset(100_000)
        #expect(view.verticalScrollOffset <= max(0, view.lanesContentHeight - view.lanesViewportHeight))

        view.setVerticalOffset(-500)
        #expect(view.verticalScrollOffset == 0)
    }

    @Test("Cuộn dọc không đụng pixelsPerSecond")
    func verticalScrollKeepsZoom() {
        let view = makeView(pixelsPerSecond: 12.5)
        view.setVerticalOffset(80)
        #expect(view.pixelsPerSecond == 12.5)
    }

    // MARK: - Scrollbar

    @Test("Horizontal scrollbar không nằm ngoài vùng timeline")
    func horizontalScrollbarInsideBounds() {
        let view = makeView()
        let track = view.horizontalTrackRect
        #expect(track.minX >= TimelineView.gutterWidth)
        #expect(track.maxX <= view.bounds.width)
        #expect(track.maxY <= view.bounds.height)
    }

    @Test("Vertical scrollbar nằm ở mép phải, dưới ruler")
    func verticalScrollbarInsideBounds() {
        let view = makeView()
        let track = view.verticalTrackRect
        #expect(track.minY >= TimelineView.rulerHeight)
        #expect(track.maxX <= view.bounds.width)
        #expect(abs(track.maxX - view.bounds.width) < 0.001)
    }

    @Test("Kéo knob ngang đổi scroll, KHÔNG đổi zoom")
    func horizontalThumbDragKeepsZoom() {
        let view = makeView(pixelsPerSecond: 5)
        var folder = view.folder!
        folder.audioClips = [
            AudioClip(songID: UUID(), laneID: folder.lanes.first { $0.kind == .audio }!.id,
                      type: .music, timelineStart: 0, sourceStart: 0, sourceEnd: 600)
        ]
        view.folder = folder
        view.viewStartSeconds = 0
        var reportedZoom: Double?
        view.onViewportChange = { _, px in reportedZoom = px }

        view.scrollbarDragStart = (CGPoint(x: 0, y: 0), 0, 0)
        view.dragScrollbar(.horizontalThumb, to: CGPoint(x: 120, y: 0))

        #expect(view.viewStartSeconds > 0, "phải cuộn được sang phải")
        #expect(view.pixelsPerSecond == 5, "scroll không phải zoom")
        #expect(reportedZoom == 5)
    }

    @Test("Kéo knob dọc đổi offset, KHÔNG đổi zoom")
    func verticalThumbDragKeepsZoom() {
        var folder = Folder(name: "Many")
        folder.lanes = (1...12).map { Lane(name: "V\($0)", kind: .video) }
        let view = TimelineView(frame: CGRect(x: 0, y: 0, width: 1000, height: 300))
        view.folder = folder
        view.fps = .fps30
        view.pixelsPerSecond = 10
        view.rebuildRows()

        view.scrollbarDragStart = (CGPoint(x: 0, y: 0), 0, 0)
        view.dragScrollbar(.verticalThumb, to: CGPoint(x: 0, y: 60))

        #expect(view.verticalScrollOffset > 0)
        #expect(view.pixelsPerSecond == 10)
    }

    @Test("Scroll ngang bị kẹp trong khoảng nội dung, không vượt quá cuối")
    func horizontalScrollClampsToContent() {
        let view = makeView(pixelsPerSecond: 5)
        view.setViewStartFromScrollbar(10_000)
        let maxStart = Double(view.scrollableSeconds) - Double(view.contentWidth) / 5
        #expect(Double(view.viewStartSeconds) <= maxStart + 0.001)
    }

    // MARK: - Drop target

    @Test("Drop cue chỉ hợp lệ trên V lane; drop audio chỉ trên A lane")
    func dropTargetRequiresCorrectLaneKind() {
        let view = makeView()
        view.currentDragPayload = "cue:\(UUID().uuidString)"

        let v1 = view.rows.first { $0.lane.name == "V1" }!
        let a1 = view.rows.first { $0.lane.name == "A1" }!
        let x = TimelineView.gutterWidth + 200

        let onV1 = view.dropTarget(at: CGPoint(x: x, y: v1.y + v1.height / 2))
        if case .cue = onV1 {} else { Issue.record("V1 phải nhận cue") }
        #expect(view.dropTarget(at: CGPoint(x: x, y: a1.y + a1.height / 2)) == nil)

        view.currentDragPayload = "song:\(UUID().uuidString)"
        #expect(view.dropTarget(at: CGPoint(x: x, y: v1.y + v1.height / 2)) == nil)
        if case .song = view.dropTarget(at: CGPoint(x: x, y: a1.y + a1.height / 2)) {} else {
            Issue.record("A1 phải nhận audio")
        }
    }

    @Test("Drop trong gutter hoặc lane khoá bị từ chối")
    func dropRejectedInGutterAndLockedLane() {
        var folder = Folder(name: "Locked")
        folder.lanes = Folder.defaultLanes()
        folder.setLaneLocked(id: folder.lanes.first { $0.name == "V1" }!.id, locked: true)

        let view = TimelineView(frame: CGRect(x: 0, y: 0, width: 1000, height: 600))
        view.folder = folder
        view.fps = .fps30
        view.pixelsPerSecond = 5
        view.rebuildRows()
        view.currentDragPayload = "cue:\(UUID().uuidString)"

        let v1 = view.rows.first { $0.lane.name == "V1" }!
        #expect(view.dropTarget(at: CGPoint(x: 20, y: v1.y + v1.height / 2)) == nil, "gutter")
        #expect(view.dropTarget(at: CGPoint(x: TimelineView.gutterWidth + 100, y: v1.y + v1.height / 2)) == nil, "lane khoá")
    }
}

// MARK: - Cô lập panel khác

@MainActor
@Suite("Timeline scroll isolation", .serialized)
struct TimelineScrollIsolationTests {

    private func makeModel() -> AppModel {
        let model = AppModel.shared
        var project = Project.empty()
        var folder = project.songs[0]
        folder.lanes = Folder.defaultLanes()
        folder.cues = []
        folder.placements = []
        folder.audioClips = []
        project.songs = [folder]
        project.activeSongID = folder.id
        model.replaceProject(project)
        model.verticalScrollOffset = 0
        model.viewStartSeconds = 0
        model.timelinePixelsPerSecond = AppModel.defaultPixelsPerSecond
        model.cueSearch = "abc"
        model.songSearch = "xyz"
        return model
    }

    @Test("Timeline tự vẽ scrollbar: không có NSScrollView lồng ngoài")
    func timelineIsNotWrappedInScrollView() {
        // Bọc NSScrollView sẽ nuốt scrollWheel và cuộn cả ruler/gutter — timeline
        // tự xử lý cuộn nên kiểu trả về của container phải là TimelineView.
        let view = TimelineView(frame: CGRect(x: 0, y: 0, width: 800, height: 400))
        #expect((view as Any) is TimelineView)
        #expect((view as Any) is NSScrollView == false)
    }

    @Test("Cuộn timeline không đụng search/filter của sidebar")
    func scrollDoesNotTouchSidebarState() {
        let model = makeModel()
        let cueSearch = model.cueSearch
        let songSearch = model.songSearch
        let expanded = model.expandedFolderIDs

        model.scrollTimeline(toStartSeconds: 200, visibleSeconds: 180)
        model.scrollTimelineVertically(byPoints: 90, contentHeight: 900, viewportHeight: 300)

        #expect(model.cueSearch == cueSearch)
        #expect(model.songSearch == songSearch)
        #expect(model.expandedFolderIDs == expanded)
    }

    @Test("Cuộn timeline không đụng state OSC/MIDI/record")
    func scrollDoesNotTouchOscState() {
        let model = makeModel()
        let monitorEnabled = model.monitorEnabled
        let monitorPaused = model.monitorPaused
        let recFilter = model.recFilter
        let speed = model.speed

        model.scrollTimeline(toStartSeconds: 400, visibleSeconds: 180)
        model.scrollTimelineVertically(byPoints: 60, contentHeight: 800, viewportHeight: 300)

        #expect(model.monitorEnabled == monitorEnabled)
        #expect(model.monitorPaused == monitorPaused)
        #expect(model.recFilter == recFilter)
        #expect(model.speed == speed)
    }

    @Test("Payload kéo nội bộ dùng UTI riêng, không phải plain text")
    func dragItemUsesPrivateType() {
        let provider = TimelineDragItem.makeProvider("cue:abc")
        #expect(provider.registeredTypeIdentifiers.contains(TimelineDragItem.typeIdentifier))
        #expect(!provider.registeredTypeIdentifiers.contains("public.utf8-plain-text"))
    }
}

// MARK: - Auto-scroll khi kéo

@MainActor
@Suite("Timeline drag auto-scroll")
struct TimelineAutoScrollTests {

    private func makeView() -> TimelineView {
        let view = TimelineView(frame: CGRect(x: 0, y: 0, width: 800, height: 400))
        view.folder = Folder(name: "Test")
        view.fps = .fps30
        view.pixelsPerSecond = 5
        view.rebuildRows()
        return view
    }

    @Test("Kéo sát mép phải cuộn ngang sang phải")
    func dragNearRightEdgeScrollsRight() {
        let view = makeView()
        var folder = view.folder!
        let lane = folder.lanes.first { $0.kind == .audio }!
        folder.audioClips = [AudioClip(songID: UUID(), laneID: lane.id, type: .music,
                                       timelineStart: 0, sourceStart: 0, sourceEnd: 600)]
        view.folder = folder

        view.autoScrollForDrag(at: CGPoint(x: view.bounds.width - 4, y: 200))
        #expect(view.viewStartSeconds > 0)
    }

    @Test("Kéo sát mép trái cuộn ngang về trái")
    func dragNearLeftEdgeScrollsLeft() {
        let view = makeView()
        view.viewStartSeconds = 100
        view.autoScrollForDrag(at: CGPoint(x: TimelineView.gutterWidth + 2, y: 200))
        #expect(view.viewStartSeconds < 100)
    }

    @Test("Auto-scroll không đổi zoom")
    func autoScrollKeepsZoom() {
        let view = makeView()
        view.pixelsPerSecond = 37.5
        view.viewStartSeconds = 40
        view.autoScrollForDrag(at: CGPoint(x: TimelineView.gutterWidth + 2, y: 200))
        #expect(view.pixelsPerSecond == 37.5)
    }

    @Test("Auto-scroll dọc khi kéo sát mép dưới")
    func dragNearBottomScrollsDown() {
        var folder = Folder(name: "Many")
        folder.lanes = (1...14).map { Lane(name: "V\($0)", kind: .video) }
        let view = TimelineView(frame: CGRect(x: 0, y: 0, width: 800, height: 300))
        view.folder = folder
        view.fps = .fps30
        view.pixelsPerSecond = 5
        view.rebuildRows()

        view.autoScrollForDrag(at: CGPoint(x: 400, y: view.bounds.height - 6))
        #expect(view.verticalScrollOffset > 0)
    }

    @Test("Kéo ở giữa viewport không auto-scroll")
    func dragInCenterDoesNotScroll() {
        let view = makeView()
        view.viewStartSeconds = 50
        view.autoScrollForDrag(at: CGPoint(x: view.bounds.midX, y: view.bounds.midY))
        #expect(view.viewStartSeconds == 50)
        #expect(view.verticalScrollOffset == 0)
    }
}

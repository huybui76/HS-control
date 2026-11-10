import Testing
import Foundation
@testable import HSControl
import HSControlCore

/// Workflow timeline: template/instance cue, resize/move, drag/drop, cuộn độc lập zoom.
///
/// Dùng chung `AppModel.shared` nên suite phải serialized để không giẫm state.
@MainActor
@Suite("Timeline cue workflow", .serialized)
struct TimelineCueWorkflowTests {

    // MARK: - Fixtures

    private func makeModel() -> AppModel {
        let model = AppModel.shared
        var project = Project.empty()
        var folder = project.songs[0]
        folder.lanes = Folder.defaultLanes()
        folder.cues = []
        folder.placements = []
        folder.audioClips = []

        let music = Song(name: "music.wav", duration: 240)
        let sfx = Song(name: "hit.wav", duration: 4)
        project.library = [music, sfx]
        project.songs = [folder]
        project.activeSongID = folder.id
        model.replaceProject(project)
        model.selectedCueIDs = []
        model.selectedClipID = nil
        model.verticalScrollOffset = 0
        model.viewStartSeconds = 0
        model.timelinePixelsPerSecond = AppModel.defaultPixelsPerSecond
        return model
    }

    private var fps: Double { AppModel.shared.transport.fps.value }

    private func laneID(_ name: String, in model: AppModel) -> UUID {
        model.activeFolder!.lanes.first { $0.name == name }!.id
    }

    // MARK: - Cue mới 3 giây

    @Test("Cue mới có duration đúng 3 giây theo timeline")
    func newCueIsThreeSeconds() {
        let model = makeModel()
        let id = model.createEmptyCue(atFrame: 300, laneName: "V1")
        let placement = model.activeFolder!.placements.first { $0.id == id }
        #expect(placement != nil)
        #expect(abs(placement!.durationFrames - Int((3.0 * fps).rounded())) <= 1)
        #expect(abs(Double(placement!.durationFrames) / fps - 3.0) < 0.05)
    }

    @Test("Cue tạo tại chỗ có start time theo vị trí thả, không theo zoom")
    func newCueStartFollowsDropPosition() {
        let model = makeModel()
        let id = model.createEmptyCue(atFrame: 450, laneName: "V1")!
        let placement = model.activeFolder!.placements.first { $0.id == id }!
        #expect(placement.frame == 450)

        // Đổi zoom không được làm mốc frame thay đổi.
        model.timelinePixelsPerSecond = 80
        #expect(model.activeFolder!.placements.first { $0.id == id }!.frame == 450)
    }

    // MARK: - Resize

    @Test("Resize mép trái đổi start, giữ nguyên end")
    func resizeLeftKeepsEnd() {
        let model = makeModel()
        let id = model.createEmptyCue(atFrame: 300, laneName: "V1")!   // 10s .. 13s @30
        model.beginInteraction("test")
        model.resizeCue(id, edge: .start, toFrame: 330)                // 11s
        model.endInteraction()

        let p = model.activeFolder!.placements.first { $0.id == id }!
        #expect(p.frame == 330)
        #expect(p.endFrame == 390, "end tuyệt đối phải giữ nguyên")
        #expect(p.durationFrames == 60)
    }

    @Test("Resize mép phải đổi end, giữ nguyên start")
    func resizeRightKeepsStart() {
        let model = makeModel()
        let id = model.createEmptyCue(atFrame: 300, laneName: "V1")!
        model.beginInteraction("test")
        model.resizeCue(id, edge: .end, toFrame: 450)
        model.endInteraction()

        let p = model.activeFolder!.placements.first { $0.id == id }!
        #expect(p.frame == 300)
        #expect(p.endFrame == 450)
        #expect(p.durationFrames == 150)
    }

    @Test("Resize mép trái không vượt quá end (duration >= 0)")
    func resizeLeftClampsAtEnd() {
        let model = makeModel()
        let id = model.createEmptyCue(atFrame: 300, laneName: "V1")!
        model.resizeCue(id, edge: .start, toFrame: 100_000)
        let p = model.activeFolder!.placements.first { $0.id == id }!
        #expect(p.frame == 390)
        #expect(p.durationFrames == 0)
    }

    @Test("Resize không phụ thuộc zoom (cùng frame -> cùng kết quả)")
    func resizeIsZoomIndependent() {
        let model = makeModel()
        let id = model.createEmptyCue(atFrame: 300, laneName: "V1")!

        model.timelinePixelsPerSecond = 0.5
        model.resizeCue(id, edge: .end, toFrame: 480)
        let atMin = model.activeFolder!.placements.first { $0.id == id }!

        model.timelinePixelsPerSecond = 800
        model.resizeCue(id, edge: .end, toFrame: 480)
        let atMax = model.activeFolder!.placements.first { $0.id == id }!

        #expect(atMin.durationFrames == atMax.durationFrames)
        #expect(atMin.endFrame == atMax.endFrame)
    }

    // MARK: - Move

    @Test("Move cue đổi timestamp, giữ duration")
    func moveCueKeepsDuration() {
        let model = makeModel()
        let id = model.createEmptyCue(atFrame: 300, laneName: "V1")!
        let before = model.activeFolder!.placements.first { $0.id == id }!

        model.beginInteraction("test")
        model.moveCue(id, toFrame: 900, toLaneName: nil)
        model.endInteraction()

        let after = model.activeFolder!.placements.first { $0.id == id }!
        #expect(after.frame == 900)
        #expect(after.durationFrames == before.durationFrames)
        #expect(after.laneName == "V1")
    }

    @Test("Move V1 -> V2", arguments: [("V1", "V2"), ("V2", "V5")])
    func moveBetweenVideoLanes(from: String, to: String) throws {
        let model = makeModel()
        // V5 chưa tồn tại -> tạo thêm lane V cho đủ.
        while model.activeFolder!.lanes.filter({ $0.kind == .video }).count < 5 {
            model.addLane(kind: .video)
        }
        let id = model.createEmptyCue(atFrame: 300, laneName: from)!
        let duration = model.activeFolder!.placements.first { $0.id == id }!.durationFrames

        model.beginInteraction("test")
        model.moveCue(id, toFrame: 300, toLaneName: to)
        model.endInteraction()

        let after = model.activeFolder!.placements.first { $0.id == id }!
        #expect(after.laneName == to)
        #expect(after.durationFrames == duration, "move không được đổi duration")
    }

    @Test("Move không đụng cue khác")
    func moveDoesNotAffectOtherCues() {
        let model = makeModel()
        let a = model.createEmptyCue(atFrame: 100, laneName: "V1")!
        let b = model.createEmptyCue(atFrame: 500, laneName: "V2")!
        let bBefore = model.activeFolder!.placements.first { $0.id == b }!

        model.moveCue(a, toFrame: 900, toLaneName: "V2")

        let bAfter = model.activeFolder!.placements.first { $0.id == b }!
        #expect(bAfter == bBefore)
    }

    // MARK: - Template / instance

    @Test("Cùng một template tạo được nhiều instance độc lập")
    func multipleInstancesAreIndependent() {
        let model = makeModel()
        let templateID = model.addCueTemplate()!

        let one = model.instantiateCue(templateID: templateID, atFrame: 0, laneName: "V1")!
        let two = model.instantiateCue(templateID: templateID, atFrame: 450, laneName: "V2")!

        #expect(model.activeFolder!.placements.count == 2)

        model.beginInteraction("test")
        model.moveCue(one, toFrame: 1500, toLaneName: "V1")
        model.endInteraction()
        model.resizeCue(two, edge: .end, toFrame: 900)

        let p1 = model.activeFolder!.placements.first { $0.id == one }!
        let p2 = model.activeFolder!.placements.first { $0.id == two }!
        #expect(p1.frame == 1500)
        #expect(p2.frame == 450)
        #expect(p2.endFrame == 900)
    }

    @Test("Xoá một instance không xoá template")
    func deleteInstanceKeepsTemplate() {
        let model = makeModel()
        let templateID = model.addCueTemplate()!
        _ = model.instantiateCue(templateID: templateID, atFrame: 0, laneName: "V1")!
        let second = model.instantiateCue(templateID: templateID, atFrame: 450, laneName: "V2")!

        model.selectedCueIDs = [second]
        model.deleteSelection()

        #expect(model.activeFolder!.cue(withID: templateID) != nil, "template phải còn")
        #expect(model.cueTemplates(in: model.activeFolder!).count == 1)
        #expect(model.activeFolder!.placements.count == 1)
    }

    @Test("Instance giữ metadata của template")
    func instanceKeepsMetadata() {
        let model = makeModel()
        let templateID = model.addCueTemplate()!
        var template = model.activeFolder!.cue(withID: templateID)!
        template.address = "/composition/layers/1/clips/1/connect"
        template.mode = .piano
        model.updateCueDefinition(template)

        let inst = model.instantiateCue(templateID: templateID, atFrame: 300, laneName: "V1")!
        let definition = model.activeFolder!.flattenedCues().first { $0.placement.id == inst }!.definition
        #expect(definition.address == template.address)
        #expect(definition.mode == .piano)
        #expect(definition.templateID == templateID)
        #expect(definition.id != templateID)
    }

    @Test("Template không hiện trong timeline khi chưa được thả")
    func templateIsNotOnTimeline() {
        let model = makeModel()
        _ = model.addCueTemplate()
        #expect(model.activeFolder!.placements.isEmpty)
        #expect(model.activeFolder!.flattenedCues().isEmpty)
    }

    // MARK: - Drag/drop cue

    @Test("Drop template vào V1/V2/các V lane bất kỳ đều tạo instance 3 giây")
    func dropCueIntoLanes() {
        let model = makeModel()
        while model.activeFolder!.lanes.filter({ $0.kind == .video }).count < 3 {
            model.addLane(kind: .video)
        }
        let templateID = model.addCueTemplate()!
        let videoLanes = model.activeFolder!.lanes.filter { $0.kind == .video }.map(\.name)

        for (index, lane) in videoLanes.enumerated() {
            let frame = 300 + index * 30
            let id = model.instantiateCue(templateID: templateID, atFrame: frame, laneName: lane)
            #expect(id != nil, "phải thả được vào \(lane)")
        }

        let placements = model.activeFolder!.placements
        #expect(placements.count == videoLanes.count)
        #expect(Set(placements.map(\.laneName)) == Set(videoLanes))
        for placement in placements {
            #expect(abs(Double(placement.durationFrames) / fps - 3.0) < 0.05)
        }
    }

    @Test("Drop cue vào lane không phải V bị từ chối")
    func dropCueIntoNonVideoRejected() {
        let model = makeModel()
        let templateID = model.addCueTemplate()!
        #expect(model.instantiateCue(templateID: templateID, atFrame: 0, laneName: "A1") == nil)
        #expect(model.instantiateCue(templateID: templateID, atFrame: 0, laneName: "R1") == nil)
        #expect(model.activeFolder!.placements.isEmpty)
    }

    @Test("Drop cue vào lane khoá bị từ chối")
    func dropCueIntoLockedLaneRejected() {
        let model = makeModel()
        let templateID = model.addCueTemplate()!
        model.toggleLaneLock(id: laneID("V1", in: model))
        #expect(model.instantiateCue(templateID: templateID, atFrame: 0, laneName: "V1") == nil)
    }

    // MARK: - Drag/drop audio

    @Test("Audio drop vào A1 và A2 đều tạo clip đúng mốc")
    func dropAudioIntoAudioLanes() {
        let model = makeModel()
        let song = model.project.library[0]

        #expect(model.addAudioClip(songID: song.id, laneID: laneID("A1", in: model), atTimelineSeconds: 12.5))
        #expect(model.addAudioClip(songID: song.id, laneID: laneID("A2", in: model), atTimelineSeconds: 60))

        let clips = model.activeFolder!.audioClips
        #expect(clips.count == 2)
        #expect(clips.contains { $0.laneID == laneID("A1", in: model) && abs($0.timelineStart - 12.5) < 0.001 })
        #expect(clips.contains { $0.laneID == laneID("A2", in: model) && abs($0.timelineStart - 60) < 0.001 })
    }

    @Test("Audio drop ngoài A lane bị từ chối")
    func dropAudioOutsideAudioLaneRejected() {
        let model = makeModel()
        let song = model.project.library[0]

        #expect(model.addAudioClip(songID: song.id, laneID: laneID("V1", in: model), atTimelineSeconds: 0) == false)
        #expect(model.addAudioClip(songID: song.id, laneID: laneID("R1", in: model), atTimelineSeconds: 0) == false)
        #expect(model.activeFolder!.audioClips.isEmpty)
    }

    @Test("Audio drop không tự tạo lane mới")
    func dropAudioDoesNotCreateLane() {
        let model = makeModel()
        let lanesBefore = model.activeFolder!.lanes.map(\.name)
        let song = model.project.library[0]

        _ = model.addAudioClip(songID: song.id, laneID: laneID("A1", in: model), atTimelineSeconds: 5)
        // Thả vào lane không tồn tại.
        _ = model.addAudioClip(songID: song.id, laneID: UUID(), atTimelineSeconds: 5)

        #expect(model.activeFolder!.lanes.map(\.name) == lanesBefore)
        #expect(model.activeFolder!.audioClips.count == 1)
    }

    @Test("Nhiều instance audio độc lập, không đổi file Library")
    func multipleAudioInstancesIndependent() {
        let model = makeModel()
        let song = model.project.library[0]
        let a1 = laneID("A1", in: model)

        _ = model.addAudioClip(songID: song.id, laneID: a1, atTimelineSeconds: 0)
        _ = model.addAudioClip(songID: song.id, laneID: a1, atTimelineSeconds: 30)

        let clips = model.activeFolder!.audioClips
        #expect(clips.count == 2)
        #expect(clips[0].id != clips[1].id)
        #expect(model.project.library.count == 2, "Library không được đổi")

        // Sửa instance 1 không đụng instance 2.
        let secondBefore = clips[1]
        model.moveClip(clips[0].id, toTimelineSeconds: 90)
        let after = model.activeFolder!.audioClips
        #expect(after.first { $0.id == secondBefore.id } == secondBefore)
    }

    // MARK: - Cuộn độc lập zoom

    @Test("Horizontal scroll không đổi zoom, không đổi timestamp")
    func horizontalScrollKeepsZoomAndTimestamps() {
        let model = makeModel()
        let templateID = model.addCueTemplate()!
        let cueID = model.instantiateCue(templateID: templateID, atFrame: 300, laneName: "V1")!
        // Cue xa ở 600s để nội dung đủ dài, cuộn 300s không bị kẹp.
        _ = model.instantiateCue(templateID: templateID, atFrame: 18_000, laneName: "V1")
        _ = model.addAudioClip(songID: model.project.library[0].id,
                               laneID: laneID("A1", in: model), atTimelineSeconds: 20)

        let zoomBefore = model.timelinePixelsPerSecond
        let cueBefore = model.activeFolder!.placements.first { $0.id == cueID }!
        let clipsBefore = model.activeFolder!.audioClips
        let durationBefore = model.activeFolder!.contentEndSeconds(fps: model.transport.fps)

        model.scrollTimeline(toStartSeconds: 300, visibleSeconds: 180)

        #expect(model.viewStartSeconds == 300)
        #expect(model.timelinePixelsPerSecond == zoomBefore)
        #expect(model.activeFolder!.placements.first { $0.id == cueID }! == cueBefore)
        #expect(model.activeFolder!.audioClips == clipsBefore)
        #expect(abs(model.activeFolder!.contentEndSeconds(fps: model.transport.fps) - durationBefore) < 0.0001)
    }

    @Test("Vertical scroll không đổi zoom, không đổi lane data")
    func verticalScrollKeepsZoomAndLanes() {
        let model = makeModel()
        for _ in 0..<8 { model.addLane(kind: .video) }
        let lanesBefore = model.activeFolder!.lanes
        let zoomBefore = model.timelinePixelsPerSecond

        model.scrollTimelineVertically(byPoints: 120, contentHeight: 900, viewportHeight: 400)
        #expect(model.verticalScrollOffset == 120)
        #expect(model.timelinePixelsPerSecond == zoomBefore)
        #expect(model.activeFolder!.lanes == lanesBefore)
    }

    @Test("Vertical scroll bị kẹp trong khoảng nội dung")
    func verticalScrollClamps() {
        let model = makeModel()
        model.scrollTimelineVertically(byPoints: -500, contentHeight: 900, viewportHeight: 400)
        #expect(model.verticalScrollOffset == 0)

        model.scrollTimelineVertically(byPoints: 10_000, contentHeight: 900, viewportHeight: 400)
        #expect(model.verticalScrollOffset == 500)
    }

    @Test("Zoom đổi xong vẫn giữ vị trí cuộn hiện tại (không reset về 0)")
    func zoomKeepsScrollPosition() {
        let model = makeModel()
        model.scrollTimeline(toStartSeconds: 300, visibleSeconds: 180)
        let scroll = model.viewStartSeconds

        model.timelinePixelsPerSecond = 20
        #expect(model.viewStartSeconds == scroll, "zoom không được là cơ chế đọc tiếp timeline")
    }

    @Test("Scroll không đụng playhead")
    func scrollKeepsPlayhead() {
        let model = makeModel()
        model.seek(toFrame: 777)
        let before = model.transport.frame

        model.scrollTimeline(toStartSeconds: 120, visibleSeconds: 180)
        model.scrollTimelineVertically(byPoints: 40, contentHeight: 800, viewportHeight: 400)

        model.refreshTransport()
        #expect(model.transport.frame == before)
    }

    // MARK: - Cue browser

    @Test("Danh sách cue của Bài chỉ chứa cue thuộc Bài đó")
    func cueBrowserIsPerFolder() {
        let model = makeModel()
        let firstFolderID = model.activeFolderID!
        let firstTemplate = model.addCueTemplate()!
        model.instantiateCue(templateID: firstTemplate, atFrame: 0, laneName: "V1")

        model.addFolder()
        let secondFolderID = model.activeFolderID!
        #expect(secondFolderID != firstFolderID)
        let secondTemplate = model.addCueTemplate()!

        #expect(model.cueTemplates(in: model.activeFolder!).map(\.id) == [secondTemplate])

        model.selectFolder(firstFolderID)
        #expect(model.cueTemplates(in: model.activeFolder!).map(\.id) == [firstTemplate])

        model.selectFolder(secondFolderID)
        #expect(model.cueTemplates(in: model.activeFolder!).map(\.id) == [secondTemplate])
    }

    @Test("+ Thêm Cue đặt tên tuần tự Cue 01, Cue 02")
    func addCueTemplateNamesSequentially() {
        let model = makeModel()
        let one = model.addCueTemplate()!
        let two = model.addCueTemplate()!
        #expect(model.activeFolder!.cue(withID: one)!.name == "Cue 01")
        #expect(model.activeFolder!.cue(withID: two)!.name == "Cue 02")
    }

    @Test("Rename chỉ đổi tên, giữ timestamp/duration/lane")
    func renameKeepsGeometry() {
        let model = makeModel()
        let templateID = model.addCueTemplate()!
        let instanceID = model.instantiateCue(templateID: templateID, atFrame: 300, laneName: "V2")!
        let before = model.activeFolder!.placements.first { $0.id == instanceID }!

        model.renameCue(definitionID: templateID, to: "Intro")

        let after = model.activeFolder!.placements.first { $0.id == instanceID }!
        #expect(model.activeFolder!.cue(withID: templateID)!.name == "Intro")
        #expect(after == before)
    }

    @Test("Folder expander bật/tắt độc lập từng Bài")
    func folderExpansionToggles() {
        let model = makeModel()
        let first = model.activeFolderID!
        model.addFolder()
        let second = model.activeFolderID!

        model.toggleFolderExpanded(first)
        #expect(model.expandedFolderIDs.contains(first))
        #expect(!model.expandedFolderIDs.contains(second))

        model.toggleFolderExpanded(second)
        #expect(model.expandedFolderIDs.contains(first))
        #expect(model.expandedFolderIDs.contains(second))

        model.toggleFolderExpanded(first)
        #expect(!model.expandedFolderIDs.contains(first))
    }

    // MARK: - Regression Phase 1

    @Test("Reset Zoom vẫn về 5 px/s sau khi cuộn")
    func resetZoomAfterScroll() {
        let model = makeModel()
        model.scrollTimeline(toStartSeconds: 600, visibleSeconds: 180)
        model.timelinePixelsPerSecond = 200

        model.resetZoom()
        #expect(model.timelinePixelsPerSecond == 5.0)
        #expect(model.viewStartSeconds == 0)
        #expect(abs(model.viewportSeconds - 180) < 0.001)
    }
}

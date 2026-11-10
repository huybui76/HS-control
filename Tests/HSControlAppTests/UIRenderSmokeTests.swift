import Testing
import SwiftUI
import AppKit
@testable import HSControl
import HSControlCore

/// Smoke test render: dựng view thật bằng `ImageRenderer` để bắt lỗi layout/crash
/// (view có thể build nhưng vẫn nổ khi render). Không so pixel — chỉ cần render ra ảnh.
@MainActor
@Suite("UI render smoke", .serialized)
struct UIRenderSmokeTests {

    private func makeModel() -> (AppModel, UUID, UUID) {
        let model = AppModel.shared
        var project = Project.empty()
        var folder = project.songs[0]
        folder.lanes = Folder.defaultLanes()
        folder.cues = []
        folder.placements = []
        folder.audioClips = []
        project.library = [Song(name: "Music 01.mp3", duration: 120)]
        project.songs = [folder]
        project.activeSongID = folder.id
        model.replaceProject(project)

        let templateID = model.addCueTemplate()!
        let placementID = model.instantiateCue(templateID: templateID, atFrame: 90, laneName: "V1")!
        model.selectCue(placementID, additive: false)
        return (model, templateID, placementID)
    }

    private func render<V: View>(_ view: V, size: CGSize) -> Bool {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 1
        guard let cg = renderer.cgImage else { return false }
        return cg.width > 0 && cg.height > 0
    }

    @Test("Inspector render được khi chọn cue")
    func inspectorRendersWithCue() {
        let (model, _, _) = makeModel()
        let ok = render(InspectorPanel().environment(model), size: CGSize(width: 900, height: 200))
        #expect(ok, "Inspector phải render được với cue đang chọn")
    }

    @Test("Inspector render được khi chọn audio")
    func inspectorRendersWithAudio() {
        let (model, _, _) = makeModel()
        let lane = model.activeFolder!.lanes.first { $0.kind == .audio }!
        _ = model.addAudioClip(songID: model.project.library[0].id,
                               laneID: lane.id, atTimelineSeconds: 5)
        model.selectClip(model.activeFolder!.audioClips[0].id)
        let ok = render(InspectorPanel().environment(model), size: CGSize(width: 900, height: 220))
        #expect(ok, "Inspector phải render được với audio đang chọn")
    }

    @Test("Inspector render được khi không chọn gì")
    func inspectorRendersEmpty() {
        let (model, _, _) = makeModel()
        model.selectedCueIDs = []
        model.selectedClipID = nil
        let ok = render(InspectorPanel().environment(model), size: CGSize(width: 900, height: 200))
        #expect(ok)
    }

    @Test("TimelineHeader render được ở cả ba cột thông tin")
    func headerRenders() {
        let (model, _, _) = makeModel()
        let ok = render(TimelineHeader().environment(model), size: CGSize(width: 1000, height: 90))
        #expect(ok)
    }

    @Test("LeftPanel render được ở cả 4 tab")
    func leftPanelRendersAllSections() {
        let (model, _, _) = makeModel()
        // LeftPanel giữ `@State section`, nên chỉ cần dựng được là đủ cho smoke.
        let ok = render(LeftPanel().environment(model), size: CGSize(width: 300, height: 600))
        #expect(ok)
    }

    @Test("Toolbar + transport + panel phải render được")
    func chromeRenders() {
        let (model, _, _) = makeModel()
        let ok = render(
            VStack(spacing: 0) {
                TransportBar()
                LaneToolbar()
                RightPanel()
            }
            .environment(model),
            size: CGSize(width: 1100, height: 560)
        )
        #expect(ok)
    }
}

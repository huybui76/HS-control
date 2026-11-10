import Testing
import Foundation
@testable import HSControl
import HSControlCore

/// Hợp đồng mà UI redesign dựa vào: tab phải, Library dùng chung, template cue theo Bài,
/// và Inspector phản ánh đúng selection.
///
/// Không kiểm pixel/layout (cần chạy app); chỉ kiểm những bất biến mà view bind vào,
/// để một thay đổi model làm sai hierarchy sẽ bị bắt.
@MainActor
@Suite("UI workflow contract", .serialized)
struct UIWorkflowContractTests {

    private func makeModel() -> AppModel {
        let model = AppModel.shared
        var project = Project.empty()
        var folder = project.songs[0]
        folder.lanes = Folder.defaultLanes()
        folder.cues = []
        folder.placements = []
        folder.audioClips = []

        project.library = [
            Song(name: "Music 01.mp3", duration: 120),
            Song(name: "Music 02.wav", duration: 90)
        ]
        project.songs = [folder]
        project.activeSongID = folder.id
        model.replaceProject(project)
        model.selectedCueIDs = []
        model.selectedClipID = nil
        model.cueSearch = ""
        model.songSearch = ""
        return model
    }

    private func laneID(_ name: String, in model: AppModel) -> UUID {
        model.activeFolder!.lanes.first { $0.name == name }!.id
    }

    // MARK: - Panel phải: OSC / LAN / GHI / MON

    @Test("Panel phải có đúng 4 tab theo thứ tự OSC, LAN, GHI, MON")
    func rightPanelTabs() {
        let tabs = AppModel.RightTab.allCases
        #expect(tabs == [.osc, .lan, .record, .monitor])
        #expect(tabs.map(\.rawValue) == ["osc", "lan", "record", "monitor"])
    }

    @Test("Mỗi tab phải có tiêu đề hiển thị")
    func rightPanelTabTitles() {
        for tab in AppModel.RightTab.allCases {
            #expect(!tab.title.isEmpty, "\(tab) thiếu title")
        }
    }

    // MARK: - Nhạc (Library) dùng chung

    @Test("Library dùng chung: chuyển Bài không đổi danh sách nhạc")
    func libraryIsSharedAcrossSongs() {
        let model = makeModel()
        let libraryBefore = model.project.library.map(\.id)

        model.addFolder()
        #expect(model.project.library.map(\.id) == libraryBefore)

        // Thả audio ở Bài mới, Library vẫn của project (không nhân bản theo Bài).
        let song = model.project.library[0]
        _ = model.addAudioClip(songID: song.id,
                               laneID: laneID("A1", in: model),
                               atTimelineSeconds: 10)
        #expect(model.project.library.map(\.id) == libraryBefore)
    }

    // MARK: - Bài → Cue hierarchy

    @Test("Mở rộng nhiều Bài cùng lúc, cue không leak giữa các Bài")
    func cueBrowserDoesNotLeakBetweenSongs() {
        let model = makeModel()
        let songOne = model.activeFolderID!
        let cueOne = model.addCueTemplate()!

        model.addFolder()
        let songTwo = model.activeFolderID!
        let cueTwo = model.addCueTemplate()!

        // `addCueTemplate` tự mở Bài đang chọn; đặt tường minh cả hai để test rõ ràng.
        model.expandedFolderIDs.insert(songOne)
        model.expandedFolderIDs.insert(songTwo)
        #expect(model.expandedFolderIDs.contains(songOne))
        #expect(model.expandedFolderIDs.contains(songTwo))

        let oneFolder = model.project.folder(withID: songOne)!
        let twoFolder = model.project.folder(withID: songTwo)!
        #expect(model.cueTemplates(in: oneFolder).map(\.id) == [cueOne])
        #expect(model.cueTemplates(in: twoFolder).map(\.id) == [cueTwo])
    }

    @Test("+ Cue tạo trong Bài đang chọn, không sang Bài khác")
    func addCueTargetsActiveSong() {
        let model = makeModel()
        let first = model.activeFolderID!
        _ = model.addCueTemplate()

        model.addFolder()
        let second = model.activeFolderID!
        _ = model.addCueTemplate()

        #expect(model.project.folder(withID: first)!.cues.count == 1)
        #expect(model.project.folder(withID: second)!.cues.count == 1)
    }

    // MARK: - Inspector phản ánh selection

    @Test("Không chọn gì thì Inspector không có đối tượng")
    func inspectorEmptyWithoutSelection() {
        let model = makeModel()
        model.selectedCueIDs = []
        model.selectedClipID = nil
        #expect(model.selectedCueDefinition == nil)
        #expect(model.selectedCuePlacements.isEmpty)
        #expect(model.selectedClip == nil)
    }

    @Test("Chọn cue thì Inspector thấy cue; chọn audio thì clip thắng")
    func inspectorFollowsSelection() {
        let model = makeModel()
        let templateID = model.addCueTemplate()!
        let placementID = model.instantiateCue(templateID: templateID, atFrame: 0, laneName: "V1")!
        _ = model.addAudioClip(songID: model.project.library[0].id,
                               laneID: laneID("A1", in: model), atTimelineSeconds: 5)

        model.selectCue(placementID, additive: false)
        // Instance có definition RIÊNG (id mới) trỏ về template qua `templateID`.
        #expect(model.selectedCueDefinition?.templateID == templateID)
        #expect(model.selectedClip == nil, "chọn cue phải bỏ chọn clip")

        model.selectClip(model.activeFolder!.audioClips[0].id)
        #expect(model.selectedClip != nil)
        #expect(model.selectedCueIDs.isEmpty, "chọn clip phải bỏ chọn cue")
        #expect(model.selectedCueDefinition == nil)
    }

    @Test("Đổi selection sang cue khác thì Inspector đổi theo, không giữ cue cũ")
    func inspectorDoesNotStaleAcrossCueChange() {
        let model = makeModel()
        let templateA = model.addCueTemplate()!
        let templateB = model.addCueTemplate()!
        let a = model.instantiateCue(templateID: templateA, atFrame: 0, laneName: "V1")!
        let b = model.instantiateCue(templateID: templateB, atFrame: 90, laneName: "V2")!

        model.selectCue(a, additive: false)
        #expect(model.selectedCueDefinition?.templateID == templateA)

        model.selectCue(b, additive: false)
        #expect(model.selectedCueDefinition?.templateID == templateB)
        #expect(model.selectedCuePlacements.map(\.id) == [b])
    }

    // MARK: - Đổi Bài thì Inspector không giữ object của Bài cũ

    @Test("Chuyển Bài xoá selection để Inspector không hiện dữ liệu Bài cũ")
    func switchingSongClearsSelection() {
        let model = makeModel()
        let firstSong = model.activeFolderID!
        let templateID = model.addCueTemplate()!
        let placementID = model.instantiateCue(templateID: templateID, atFrame: 0, laneName: "V1")!
        model.selectCue(placementID, additive: false)

        model.addFolder()
        #expect(model.activeFolderID != firstSong)
        #expect(model.selectedCueIDs.isEmpty)
        #expect(model.selectedClipID == nil)
        #expect(model.selectedCueDefinition == nil)
    }

    // MARK: - Nhãn tab trái

    @Test("Tab trái đủ 4 mục Bài / Nhạc / Lưu / Mở")
    func leftPanelSections() {
        #expect(LeftPanel.Section.allCases.count == 4)
        #expect(LeftPanel.Section.allCases.map(\.rawValue) == ["songs", "library", "save", "open"])
        for section in LeftPanel.Section.allCases {
            #expect(!section.title.isEmpty, "\(section) thiếu title")
        }
    }

    // MARK: - Zoom/scroll vẫn độc lập sau redesign

    @Test("Redesign không đổi zoom mặc định / reset")
    func zoomDefaultsUnchanged() {
        let model = makeModel()
        #expect(AppModel.defaultPixelsPerSecond == 5.0)
        #expect(AppModel.minPixelsPerSecond == 0.5)
        #expect(AppModel.maxPixelsPerSecond == 800)

        model.timelinePixelsPerSecond = 400
        model.resetZoom()
        #expect(model.timelinePixelsPerSecond == 5.0)
        #expect(abs(model.viewportSeconds - 180) < 0.001)
    }

    @Test("Scroll vẫn không đổi zoom và không đổi timestamp cue")
    func scrollStillIndependent() {
        let model = makeModel()
        let templateID = model.addCueTemplate()!
        let placementID = model.instantiateCue(templateID: templateID, atFrame: 300, laneName: "V1")!
        let before = model.activeFolder!.placements.first { $0.id == placementID }!

        model.scrollTimeline(toStartSeconds: 120, visibleSeconds: 180)
        model.scrollTimelineVertically(byPoints: 40, contentHeight: 900, viewportHeight: 400)

        #expect(model.timelinePixelsPerSecond == 5.0)
        #expect(model.activeFolder!.placements.first { $0.id == placementID }! == before)
    }
}

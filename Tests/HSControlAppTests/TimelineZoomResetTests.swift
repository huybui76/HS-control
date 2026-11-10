import Testing
import Foundation
@testable import HSControl
import HSControlCore

/// Hồi quy cho "Reset Zoom": mốc mặc định là 5 px/s (khung 180 s), KHÔNG phải midpoint
/// của slider logarit (~20 px/s). Reset chỉ đổi state xem, không đụng dữ liệu/thời gian.
///
/// Dùng chung AppModel.shared nên suite phải serialized để các test không giẫm state.
@MainActor
@Suite("Timeline zoom reset", .serialized)
struct TimelineZoomResetTests {

    private func makeModel() -> AppModel {
        let model = AppModel.shared
        var project = Project.empty()
        var folder = project.songs[0]
        let audioLaneID = folder.lanes.first { $0.kind == .audio }!.id
        let recordLane = folder.lanes.first { $0.kind == .record }!

        let music = Song(name: "music.wav", duration: 240)
        let sfx = Song(name: "hit.wav", duration: 3)
        project.library = [music, sfx]

        folder.cues = [
            CueDefinition(name: "Intro", address: "/composition/layers/1/clips/1/connect"),
            CueDefinition(name: "Hit", address: "/composition/layers/2/clips/2/connect")
        ]
        folder.placements = [
            CuePlacement(cueID: folder.cues[0].id, frame: 30, laneName: recordLane.name),
            CuePlacement(cueID: folder.cues[1].id, frame: 900, laneName: recordLane.name)
        ]
        folder.audioClips = [
            AudioClip(songID: music.id, laneID: audioLaneID, type: .music,
                      timelineStart: 12.5, sourceStart: 1.25, sourceEnd: 201.25),
            AudioClip(songID: sfx.id, laneID: audioLaneID, type: .sfx,
                      timelineStart: 60, sourceStart: 0, sourceEnd: 2.5)
        ]
        project.songs = [folder]
        project.activeSongID = folder.id
        model.replaceProject(project)
        return model
    }

    private func zoomToSomethingElse(_ model: AppModel) {
        model.timelinePixelsPerSecond = 120
        model.viewStartSeconds = 42
    }

    @Test("resetZoom đưa về đúng 5 px/s")
    func resetGivesDefaultPixelsPerSecond() {
        let model = makeModel()
        zoomToSomethingElse(model)
        model.resetZoom()
        #expect(model.timelinePixelsPerSecond == 5.0)
        #expect(AppModel.defaultPixelsPerSecond == 5.0)
    }

    @Test("resetZoom cho viewport khoảng 180 giây")
    func resetGivesDefaultViewport() {
        let model = makeModel()
        model.timelinePixelsPerSecond = 800
        model.resetZoom()
        #expect(abs(model.viewportSeconds - 180) < 0.001, "viewport=\(model.viewportSeconds)")
        #expect(abs(AppModel.defaultViewportSeconds - 180) < 0.001)
    }

    @Test("resetZoom không đổi timestamp cue")
    func resetKeepsCueTimestamps() {
        let model = makeModel()
        let before = model.activeFolder!.placements.map { ($0.id, $0.frame, $0.durationFrames) }
        zoomToSomethingElse(model)
        model.resetZoom()
        let after = model.activeFolder!.placements.map { ($0.id, $0.frame, $0.durationFrames) }
        #expect(before.count == after.count)
        for (lhs, rhs) in zip(before, after) {
            #expect(lhs.0 == rhs.0)
            #expect(lhs.1 == rhs.1)
            #expect(lhs.2 == rhs.2)
        }
    }

    @Test("resetZoom không đổi timestamp audio")
    func resetKeepsAudioTimestamps() {
        let model = makeModel()
        let before = model.activeFolder!.audioClips.map {
            ($0.id, $0.timelineStart, $0.sourceStart, $0.sourceEnd)
        }
        zoomToSomethingElse(model)
        model.resetZoom()
        let after = model.activeFolder!.audioClips.map {
            ($0.id, $0.timelineStart, $0.sourceStart, $0.sourceEnd)
        }
        #expect(before.count == after.count)
        for (lhs, rhs) in zip(before, after) {
            #expect(lhs.0 == rhs.0)
            #expect(lhs.1 == rhs.1)
            #expect(lhs.2 == rhs.2)
            #expect(lhs.3 == rhs.3)
        }
    }

    @Test("resetZoom không đổi duration project")
    func resetKeepsProjectDuration() {
        let model = makeModel()
        let fps = model.transport.fps
        let beforeContentEnd = model.activeFolder!.contentEndSeconds(fps: fps)
        let beforeDuration = model.engine.snapshot().timelineDurationSeconds
        zoomToSomethingElse(model)
        model.resetZoom()
        let afterContentEnd = model.activeFolder!.contentEndSeconds(fps: fps)
        let afterDuration = model.engine.snapshot().timelineDurationSeconds
        #expect(abs(beforeContentEnd - afterContentEnd) < 0.0001)
        #expect(abs(beforeDuration - afterDuration) < 0.0001)
    }

    @Test("resetZoom không đổi playhead khi đang tạm dừng")
    func resetKeepsPlayheadPaused() {
        let model = makeModel()
        model.seek(toFrame: 1234)
        let before = model.transport.frame
        zoomToSomethingElse(model)
        model.resetZoom()
        model.refreshTransport()
        #expect(model.transport.frame == before)
    }

    @Test("resetZoom không đổi playhead khi timeline đang chạy")
    func resetKeepsPlayheadPlaying() {
        let model = makeModel()
        model.seek(toFrame: 300)
        model.togglePlay()
        defer { model.stop() }
        Thread.sleep(forTimeInterval: 0.12)
        let before = model.transport.frame
        #expect(before > 300, "playhead phải đang tiến: \(before)")
        model.resetZoom()
        model.refreshTransport()
        let after = model.transport.frame
        #expect(after >= before, "reset không được tua lùi playhead: \(before) -> \(after)")
    }

    @Test("Mapping slider logarit 0.5 -> 800 giữ nguyên")
    func logarithmicSliderMapping() {
        let model = makeModel()

        model.zoomSlider = 0
        #expect(abs(model.timelinePixelsPerSecond - 0.5) < 1e-9)

        model.zoomSlider = 1
        #expect(abs(model.timelinePixelsPerSecond - 800) < 1e-9)

        // Midpoint vẫn là trung bình nhân (log), KHÔNG phải zoom mặc định.
        model.zoomSlider = 0.5
        #expect(abs(model.timelinePixelsPerSecond - 20) < 1e-6)
        #expect(model.timelinePixelsPerSecond != AppModel.defaultPixelsPerSecond)

        // Round-trip vị trí slider của zoom hiện tại.
        model.timelinePixelsPerSecond = 5
        #expect(abs(model.zoomSlider - (log(5) - log(0.5)) / (log(800) - log(0.5))) < 1e-9)
    }

    @Test("Min/max zoom vẫn được kẹp đúng")
    func minMaxZoomClamp() {
        let model = makeModel()

        model.timelinePixelsPerSecond = 0.01
        #expect(model.timelinePixelsPerSecond == 0.5)

        model.timelinePixelsPerSecond = 10_000
        #expect(model.timelinePixelsPerSecond == 800)

        model.zoomSlider = -5
        #expect(abs(model.timelinePixelsPerSecond - 0.5) < 1e-9)

        model.zoomSlider = 5
        #expect(abs(model.timelinePixelsPerSecond - 800) < 1e-9)
    }
}

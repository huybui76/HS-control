import Testing
import Foundation
@testable import HSControlCore

/// Lane CRUD và khoá lane — bất biến vận hành show.
///
/// Khoá CHỈ chặn sửa; xem và phát vẫn bình thường. Đây là yêu cầu nghiệp vụ đã chốt.
@Suite("Lane management")
struct LaneManagementTests {

    private func folder() -> Folder { Folder(name: "Bài") }

    // MARK: - Thêm lane

    @Test("Thêm lane V/A/R tăng đúng số lượng và đặt sau lane cùng loại")
    func addLaneAppendsAfterSameKind() {
        var f = folder()
        let before = f.lanes.count

        let v3 = f.addLane(kind: .video)
        #expect(v3?.name == "V3")
        #expect(f.lanes.count == before + 1)

        // V3 phải nằm ngay sau V2, trước A1.
        let names = f.lanes.map(\.name)
        let v3Index = names.firstIndex(of: "V3")!
        let a1Index = names.firstIndex(of: "A1")!
        #expect(v3Index < a1Index)
        #expect(names[v3Index - 1] == "V2")
    }

    @Test("Thêm nhiều lane liên tiếp không trùng tên")
    func addManyLanesNoDuplicateNames() {
        var f = folder()
        for _ in 0..<10 { f.addLane(kind: .audio) }
        let audioNames = f.lanes.filter { $0.kind == .audio }.map(\.name)
        #expect(Set(audioNames).count == audioNames.count, "trùng tên: \(audioNames)")
    }

    @Test("Thêm lane sau khi xoá lane giữa chừng không sinh tên trùng")
    func addAfterRemovalNoDuplicate() {
        var f = folder()
        let a2 = f.lanes.first { $0.name == "A2" }!.id
        let removed = f.removeLane(id: a2)
        #expect(removed)
        let added = f.addLane(kind: .audio)
        #expect(added != nil)
        let names = f.lanes.map(\.name)
        #expect(Set(names).count == names.count, "trùng tên: \(names)")
    }

    // MARK: - Quy tắc lane cuối cùng

    @Test("Không xoá được lane cuối cùng của mỗi loại")
    func cannotRemoveLastOfKind() {
        var f = Folder(name: "Chỉ một lane", lanes: [
            Lane(name: "V1", kind: .video),
            Lane(name: "A1", kind: .audio),
            Lane(name: "R1", kind: .record)
        ])
        #expect(f.canRemoveLane(id: f.lanes[0].id) == false)
        #expect(f.canRemoveLane(id: f.lanes[1].id) == false)
        #expect(f.canRemoveLane(id: f.lanes[2].id) == false)
        let removedAny = f.removeLane(id: f.lanes[0].id)
        #expect(removedAny == false)
        #expect(f.lanes.count == 3)
    }

    @Test("Xoá được khi còn lane khác cùng loại")
    func canRemoveWhenKindRemains() {
        var f = folder()
        let a1 = f.lanes.first { $0.name == "A1" }!.id
        #expect(f.canRemoveLane(id: a1))
        let removedA1 = f.removeLane(id: a1)
        #expect(removedA1)
        #expect(f.lane(withID: a1) == nil)
        #expect(f.lanes.contains { $0.name == "A2" })
    }

    // MARK: - Xoá lane dọn dữ liệu

    @Test("Xoá lane xoá cue trên lane đó nhưng giữ cue ở lane khác")
    func removeLaneRemovesOnlyItsCues() {
        var f = folder()
        let a1 = f.lanes.first { $0.name == "A1" }!.id
        let a2 = f.lanes.first { $0.name == "A2" }!.id

        let cue1 = CueDefinition(name: "C1", address: "/a1")
        let cue2 = CueDefinition(name: "C2", address: "/a2")
        f.cues = [cue1, cue2]
        f.placements = [
            CuePlacement(cueID: cue1.id, frame: 10, laneName: "A1"),
            CuePlacement(cueID: cue2.id, frame: 20, laneName: "A2")
        ]

        let removed = f.removeLane(id: a1)
        #expect(removed)

        #expect(f.placements.count == 1)
        #expect(f.placements[0].laneName == "A2")
        // Definition của cue trên A1 bị xoá vì mồ côi.
        #expect(f.cue(withID: cue1.id) == nil)
        // Definition của cue trên A2 còn nguyên.
        #expect(f.cue(withID: cue2.id) != nil)
        _ = a2
    }

    @Test("Xoá lane giữ definition còn placement ở lane khác")
    func removeLaneKeepsSharedDefinition() {
        var f = folder()
        let a1 = f.lanes.first { $0.name == "A1" }!.id
        let shared = CueDefinition(name: "Shared", address: "/shared")
        f.cues = [shared]
        f.placements = [
            CuePlacement(cueID: shared.id, frame: 10, laneName: "A1"),
            CuePlacement(cueID: shared.id, frame: 20, laneName: "A2")
        ]

        let removed = f.removeLane(id: a1)
        #expect(removed)

        // Definition dùng chung phải còn vì A2 vẫn trỏ tới.
        #expect(f.cue(withID: shared.id) != nil)
        #expect(f.placements.count == 1)
    }

    @Test("Xoá lane audio xoá clip nhưng KHÔNG xoá Song trong Library")
    func removeLaneKeepsLibrarySongs() {
        var f = folder()
        var project = Project.empty()
        let song = Song(name: "keep.wav", duration: 60)
        project.library = [song]
        project.songs = [f]

        let a1 = f.lanes.first { $0.name == "A1" }!.id
        f.audioClips = [AudioClip(songID: song.id, laneID: a1, type: .music,
                                  timelineStart: 0, sourceStart: 0, sourceEnd: 60)]
        project.songs[0] = f

        var editable = project.songs[0]
        let removed = editable.removeLane(id: a1)
        #expect(removed)
        project.songs[0] = editable

        #expect(project.songs[0].audioClips.isEmpty, "clip phải bị xoá khỏi timeline")
        #expect(project.library.count == 1, "Song trong Library KHÔNG được xoá")
        #expect(project.library[0].id == song.id)
    }

    @Test("Xoá lane REC chuyển recLaneID sang lane R còn lại")
    func removeRecLaneReassigns() {
        var f = folder()
        let r1 = f.lanes.first { $0.name == "R1" }!.id
        f.recLaneID = r1

        let removed = f.removeLane(id: r1)
        #expect(removed)
        #expect(f.recLaneID != r1)
        #expect(f.recLaneID == f.lanes.first { $0.kind == .record }?.id)
    }

    @Test("Đếm cue/clip đúng cho hộp thoại xác nhận")
    func deletionSummaryCounts() {
        var f = folder()
        let a1 = f.lanes.first { $0.name == "A1" }!.id
        let cues = (0..<3).map { CueDefinition(name: "C\($0)", address: "/c/\($0)") }
        f.cues = cues
        f.placements = cues.enumerated().map { index, cue in
            CuePlacement(cueID: cue.id, frame: index * 10, laneName: "A1")
        }
        f.audioClips = [
            AudioClip(songID: UUID(), laneID: a1, type: .music,
                      timelineStart: 0, sourceStart: 0, sourceEnd: 10),
            AudioClip(songID: UUID(), laneID: a1, type: .sfx,
                      timelineStart: 5, sourceStart: 0, sourceEnd: 5)
        ]

        #expect(f.cueCount(onLaneID: a1) == 3)
        #expect(f.clipCount(onLaneID: a1) == 2)
    }

    // MARK: - Khoá lane

    @Test("Bật/tắt khoá lane")
    func toggleLock() {
        var f = folder()
        let a1 = f.lanes.first { $0.name == "A1" }!.id

        #expect(f.isLaneLocked(id: a1) == false)
        let didLock = f.setLaneLocked(id: a1, locked: true)
        #expect(didLock)
        #expect(f.isLaneLocked(id: a1))
        let didUnlock = f.setLaneLocked(id: a1, locked: false)
        #expect(didUnlock)
        #expect(f.isLaneLocked(id: a1) == false)
    }

    @Test("Tra khoá theo tên lane (cue dùng tên, không dùng ID)")
    func lockLookupByName() {
        var f = folder()
        let a1 = f.lanes.first { $0.name == "A1" }!.id
        f.setLaneLocked(id: a1, locked: true)

        #expect(f.isLaneLocked(named: "A1"))
        #expect(f.isLaneLocked(named: "A2") == false)
        #expect(f.isLaneLocked(named: "không tồn tại") == false)
    }

    @Test("Khoá lane này không ảnh hưởng lane khác")
    func lockIsPerLane() {
        var f = folder()
        let a1 = f.lanes.first { $0.name == "A1" }!.id
        f.setLaneLocked(id: a1, locked: true)

        for lane in f.lanes where lane.id != a1 {
            #expect(lane.isLocked == false, "\(lane.name) bị khoá nhầm")
        }
    }

    @Test("Khoá KHÔNG xoá dữ liệu và KHÔNG đổi vị trí cue")
    func lockPreservesData() {
        var f = folder()
        let a1 = f.lanes.first { $0.name == "A1" }!.id
        let cue = CueDefinition(name: "C", address: "/c")
        f.cues = [cue]
        f.placements = [CuePlacement(cueID: cue.id, frame: 42, laneName: "A1")]
        f.audioClips = [AudioClip(songID: UUID(), laneID: a1, type: .music,
                                  timelineStart: 0, sourceStart: 0, sourceEnd: 10)]

        f.setLaneLocked(id: a1, locked: true)

        // Dữ liệu phải còn nguyên -> vẫn xem và phát được bình thường.
        #expect(f.placements.count == 1)
        #expect(f.placements[0].frame == 42)
        #expect(f.audioClips.count == 1)
        #expect(f.flattenedCues().count == 1)
        #expect(f.contentEndSeconds(fps: .default) > 0)
    }

    @Test("Lane khoá vẫn đóng góp vào contentEnd (vẫn phát bình thường)")
    func lockedLaneStillPlays() {
        var f = folder()
        let a1 = f.lanes.first { $0.name == "A1" }!.id
        f.audioClips = [AudioClip(songID: UUID(), laneID: a1, type: .music,
                                  timelineStart: 0, sourceStart: 0, sourceEnd: 120)]
        f.setLaneLocked(id: a1, locked: true)

        let end = f.contentEndSeconds(fps: .default)
        #expect(abs(end - 120) < 0.001, "end=\(end)")
    }
}

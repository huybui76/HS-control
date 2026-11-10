import Foundation
import CoreGraphics
import HSControlCore

/// Workflow cue: template trong danh sách Bài, instance trên timeline, resize/move.
///
/// Tách khỏi `AppModel+Timeline` để không đụng phần zoom/ruler đã khoá ở QA Phase 1.
/// Mọi mốc thời gian đi qua frame — cùng đơn vị với `CuePlacement` — nên resize/move
/// không phụ thuộc zoom.
extension AppModel {

    /// Cue mới (tạo tại chỗ hoặc thả từ danh sách) dài đúng 3 giây THEO TIMELINE.
    static let defaultCueDurationSeconds: Double = 3.0

    enum CueResizeEdge {
        case start
        case end
    }

    /// 3 giây quy ra frame theo fps hiện tại. Không liên quan pixels-per-second.
    var defaultCueDurationFrames: Int {
        max(1, Int((Self.defaultCueDurationSeconds * transport.fps.value).rounded()))
    }

    /// Template cue = definition chưa được sinh ra từ template khác.
    ///
    /// Instance (bản sao khi thả vào timeline) có `templateID != nil` nên không hiện
    /// trong danh sách — xoá instance không bao giờ xoá template.
    func cueTemplates(in folder: Folder) -> [CueDefinition] {
        folder.cues.filter { $0.templateID == nil }
    }

    /// Tên cue kế tiếp: "Cue 01", "Cue 02", ...
    func nextCueName(in folder: Folder) -> String {
        var highest = 0
        for cue in folder.cues {
            let name = cue.name
            guard name.hasPrefix("Cue ") else { continue }
            if let value = Int(name.dropFirst(4)) { highest = max(highest, value) }
        }
        return String(format: "Cue %02d", highest + 1)
    }

    /// `+ Thêm Cue`: tạo template ngay trong Bài đang chọn, không mở dialog.
    ///
    /// Template chưa nằm trên timeline; người dùng kéo nó vào V lane để tạo instance.
    @discardableResult
    func addCueTemplate() -> UUID? {
        guard var folder = activeFolder else { return nil }
        let definition = CueDefinition(
            name: nextCueName(in: folder),
            address: "",
            args: [],
            mode: .trigger
        )
        folder.cues.append(definition)
        commitFolder(folder, label: Loc.t("undo.addCue"))
        if let id = activeFolderID { expandedFolderIDs.insert(id) }
        return definition.id
    }

    /// Thả một template vào timeline: tạo INSTANCE độc lập.
    ///
    /// Definition được nhân bản (UUID mới, `templateID` trỏ về template) nên sửa/xoá
    /// instance không ảnh hưởng template hay instance khác. Chỉ nhận V lane đang tồn tại.
    @discardableResult
    func instantiateCue(templateID: UUID, atFrame frame: Int, laneName: String) -> UUID? {
        guard var folder = activeFolder,
              let template = folder.cue(withID: templateID) else { return nil }
        guard let lane = folder.lane(named: laneName), lane.kind == .video else { return nil }
        guard !lane.isLocked else {
            statusMessage = Loc.t("lane.lockedHint")
            return nil
        }

        var instance = template
        instance.id = UUID()
        instance.templateID = template.id
        folder.cues.append(instance)

        let placement = CuePlacement(
            cueID: instance.id,
            frame: max(0, frame),
            durationFrames: defaultCueDurationFrames,
            laneName: laneName
        )
        folder.placements.append(placement)
        commitFolder(folder, label: Loc.t("undo.addCue"))
        selectedCueIDs = [placement.id]
        selectedClipID = nil
        return placement.id
    }

    /// Resize một mép. Mép đối diện giữ nguyên timestamp TUYỆT ĐỐI.
    ///
    /// `toFrame` là frame đã tính từ `frame(forX:)` của timeline, nên kết quả không
    /// phụ thuộc zoom. Dùng `commitFolderNoUndo` trong lúc kéo; undo do
    /// `beginInteraction`/`endInteraction` gộp thành một bước.
    func resizeCue(_ placementID: UUID, edge: CueResizeEdge, toFrame frame: Int) {
        guard var folder = activeFolder,
              let index = folder.placements.firstIndex(where: { $0.id == placementID }) else { return }
        guard !folder.isLaneLocked(named: folder.placements[index].laneName) else { return }

        let placement = folder.placements[index]
        switch edge {
        case .start:
            let end = placement.endFrame
            let newStart = min(max(0, frame), end)
            folder.placements[index].frame = newStart
            folder.placements[index].durationFrames = end - newStart
        case .end:
            let newEnd = max(placement.frame, frame)
            folder.placements[index].durationFrames = newEnd - placement.frame
        }
        commitFolderNoUndo(folder)
    }

    /// Move cue theo X (frame) và Y (lane). Duration giữ nguyên, không tạo bản sao.
    ///
    /// Lane đích hợp lệ khi tồn tại, không khoá, và CÙNG LOẠI với lane hiện tại — nên
    /// cue trên V di chuyển được sang bất kỳ V lane nào, nhưng không rơi sang A/R.
    func moveCue(_ placementID: UUID, toFrame frame: Int, toLaneName laneName: String?) {
        guard var folder = activeFolder,
              let index = folder.placements.firstIndex(where: { $0.id == placementID }) else { return }
        guard !folder.isLaneLocked(named: folder.placements[index].laneName) else { return }

        folder.placements[index].frame = max(0, frame)

        if let laneName,
           let target = folder.lane(named: laneName),
           let source = folder.lane(named: folder.placements[index].laneName),
           !target.isLocked,
           target.id != source.id,
           target.kind == source.kind {
            folder.placements[index].laneName = target.name
        }
        commitFolderNoUndo(folder)
    }

    /// Đổi tên cue trong danh sách (double-click / context menu).
    ///
    /// Chỉ đổi `name`; giữ nguyên timestamp, duration, lane và identity.
    func renameCue(definitionID: UUID, to name: String) {
        guard var folder = activeFolder,
              let index = folder.cues.firstIndex(where: { $0.id == definitionID }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != folder.cues[index].name else { return }
        folder.cues[index].name = trimmed
        commitFolder(folder, label: Loc.t("undo.editCue"))
    }

    /// Expander trong panel Bài: mỗi Bài giữ trạng thái mở riêng.
    func toggleFolderExpanded(_ id: UUID) {
        if expandedFolderIDs.contains(id) {
            expandedFolderIDs.remove(id)
        } else {
            expandedFolderIDs.insert(id)
        }
    }
}

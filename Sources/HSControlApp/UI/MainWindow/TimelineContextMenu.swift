import AppKit
import HSControlCore

/// Menu ngữ cảnh timeline (chuột phải).
///
/// Nằm ở file riêng để TimelineView chỉ còn phần vẽ + tương tác chuột trái.
/// Ở đây chỉ dựng NSMenu và chuyển lệnh về model qua callback.
extension TimelineView {

    struct CueInsertRequest {
        var frame: Int
        var laneName: String?
    }

    /// Điểm vào từ `rightMouseDown`.
    func handleRightClick(_ event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)

        // Chuột phải ở gutter: menu thao tác lane.
        if point.x < Self.gutterWidth {
            if let row = rows.first(where: { point.y >= $0.y && point.y < $0.y + $0.height }) {
                showLaneMenu(for: row, event: event)
            }
            return
        }

        let targetFrame = Int(frame(forX: point.x).rounded())
        let laneName = laneName(at: point)
        let hasCue = hitCue(at: point) != nil

        // Chọn đúng object dưới con trỏ trước, để Copy/Cut/Xoá tác động đúng.
        if let cueID = hitCue(at: point) {
            if !selectedCueIDs.contains(cueID) { onSelectCue?(cueID, false) }
        } else if let hit = hitClip(at: point) {
            onSelectClip?(hit.clip.id)
        }

        let menu = NSMenu()
        menu.autoenablesItems = false

        let addItem = NSMenuItem(title: Loc.t("cue.addHere"),
                                 action: #selector(menuAddCueAtPointer(_:)), keyEquivalent: "")
        addItem.target = self
        addItem.representedObject = CueInsertRequest(frame: targetFrame, laneName: laneName)
        addItem.isEnabled = laneName != nil && !(laneName.map { isLaneLocked($0) } ?? true)
        menu.addItem(addItem)
        menu.addItem(.separator())

        add(menu, Loc.t("menu.copy"), #selector(menuCopy))
        add(menu, Loc.t("menu.cut"), #selector(menuCut))
        add(menu, Loc.t("menu.paste"), #selector(menuPaste))

        // Rename chỉ áp cho cue (không áp cho clip audio).
        if let cueID = hitCue(at: point),
           let definitionID = folder?.flattenedCues().first(where: { $0.placement.id == cueID })?.definition.id {
            menu.addItem(.separator())
            let renameItem = NSMenuItem(title: Loc.t("cue.rename"),
                                        action: #selector(menuRenameCue(_:)), keyEquivalent: "")
            renameItem.target = self
            renameItem.representedObject = definitionID
            menu.addItem(renameItem)
        }

        if hasCue || selectedClipID != nil {
            menu.addItem(.separator())
            add(menu, Loc.t("menu.duplicate"), #selector(menuDuplicate))
            add(menu, Loc.t("menu.delete"), #selector(menuDelete))
        }

        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    private func add(_ menu: NSMenu, _ title: String, _ action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }

    /// Lane có khoá không (dùng để mờ mục "Thêm cue").
    private func isLaneLocked(_ name: String) -> Bool {
        folder?.isLaneLocked(named: name) ?? false
    }

    @objc func menuAddCueAtPointer(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? CueInsertRequest,
              let laneName = request.laneName else { return }
        onCreateEmptyCue?(request.frame, laneName)
    }

    @objc func menuRenameCue(_ sender: NSMenuItem) {
        guard let definitionID = sender.representedObject as? UUID else { return }
        onRequestRenameCue?(definitionID)
    }

    @objc func menuCopy() { onContextAction?(.copy) }
    @objc func menuCut() { onContextAction?(.cut) }
    @objc func menuPaste() { onContextAction?(.paste) }
    @objc func menuDuplicate() { onContextAction?(.duplicate) }
    @objc func menuDelete() { onContextAction?(.delete) }

    /// Menu gutter: khoá / xoá lane.
    func showLaneMenu(for row: TimelineRow, event: NSEvent) {
        let menu = NSMenu()
        let lockItem = NSMenuItem(
            title: row.lane.isLocked ? Loc.t("lane.unlock") : Loc.t("lane.lock"),
            action: #selector(menuToggleLock(_:)), keyEquivalent: ""
        )
        lockItem.target = self
        lockItem.representedObject = row.lane.id
        menu.addItem(lockItem)

        menu.addItem(.separator())
        let delItem = NSMenuItem(title: Loc.t("lane.remove"),
                                 action: #selector(menuRemoveLane(_:)), keyEquivalent: "")
        delItem.target = self
        delItem.representedObject = row.lane.id
        delItem.isEnabled = folder?.canRemoveLane(id: row.lane.id) ?? false
        menu.addItem(delItem)

        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc func menuToggleLock(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        onToggleLaneLock?(id)
    }

    @objc func menuRemoveLane(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        onRequestRemoveLane?(id)
    }
}

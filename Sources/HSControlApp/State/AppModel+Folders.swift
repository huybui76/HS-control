import Foundation
import AppKit
import HSControlCore
import Observation

/// Bài (Folder) và Library: chuyển Bài, nhân bản, xoá, import file audio.
///
/// Tất cả state ở đây thuộc @MainActor của AppModel; tách file chỉ để giữ mỗi file < 500 dòng.
extension AppModel {

    // MARK: - Thư viện file

    func cachedSongURL(_ songID: UUID) -> URL? {
        songURLs[songID]
    }

    /// Đẩy toàn bộ mapping sang hub để engine tra được từ background queue.
    func syncHubSongURLs() {
        for (songID, url) in songURLs { hub.setSongURL(url, for: songID) }
        hub.setTargets(targets)
        hub.setMonitor(enabled: monitorEnabled, paused: monitorPaused)
    }

    func resolveLibraryURLs() {
        for song in project.library where songURLs[song.id] == nil {
            guard !song.bookmark.isEmpty else { continue }
            do {
                let resolved = try BookmarkStore.resolveStoppable(song.bookmark)
                songURLs[song.id] = resolved.url
                hub.setSongURL(resolved.url, for: song.id)
                securityScopes[song.id] = resolved.stop
            } catch {
                continue
            }
        }
    }

    /// Import file audio: tạo Bookmark + probe metadata ở background.
    func importSongs(urls: [URL]) {
        for url in urls {
            let didAccess = url.startAccessingSecurityScopedResource()
            do {
                let bookmark = try BookmarkStore.makeBookmark(for: url)
                let probe = try AudioProbe.probe(url: url)
                let song = Song(
                    name: url.lastPathComponent,
                    bookmark: bookmark,
                    relativeHint: url.lastPathComponent,
                    duration: probe.duration,
                    sampleRate: probe.sampleRate,
                    channelCount: probe.channelCount,
                    fileSize: probe.fileSize
                )
                project.library.append(song)
                songURLs[song.id] = url
                hub.setSongURL(url, for: song.id)
                if didAccess {
                    let captured = url
                    securityScopes[song.id] = { captured.stopAccessingSecurityScopedResource() }
                }
                markDirty()
            } catch {
                statusMessage = Loc.t("status.importFailed") + ": \(url.lastPathComponent)"
            }
        }
        saveAutosaveSoon()
    }

    func removeSong(_ songID: UUID) {
        // Xoá khỏi Library không xoá file; các Bài tham chiếu sẽ mất tiếng cho tới khi thêm lại.
        project.library.removeAll { $0.id == songID }
        songURLs.removeValue(forKey: songID)
        hub.removeSongURL(for: songID)
        securityScopes.removeValue(forKey: songID)
        markDirty()
    }

    /// Thêm clip vào lane audio hiện có. Mỗi lần thả là một instance mới.
    ///
    /// Chỉ nhận A lane ĐANG TỒN TẠI và không khoá. Không tự tạo lane mới, không đổi
    /// sang V/R khi thả sai chỗ — trả false để tầng view biết drop bị từ chối.
    @discardableResult
    func addAudioClip(songID: UUID, laneID: UUID, atTimelineSeconds: Double, type: AudioClipType = .music) -> Bool {
        guard var folder = activeFolder,
              let lane = folder.lane(withID: laneID),
              lane.kind == .audio else { return false }
        guard !lane.isLocked else {
            statusMessage = Loc.t("lane.lockedHint")
            return false
        }
        let duration = project.song(withID: songID)?.duration ?? 0
        guard duration > 0 else { return false }
        let clip = AudioClip(
            songID: songID,
            laneID: laneID,
            type: type,
            timelineStart: max(0, atTimelineSeconds),
            sourceStart: 0,
            sourceEnd: duration
        )
        folder.audioClips.append(clip)
        commitFolder(folder, label: Loc.t("undo.addClip"))
        selectedClipID = clip.id
        return true
    }

    // MARK: - Bài

    var activeFolder: Folder? {
        project.folder(withID: selectedFolderID ?? project.activeSongID)
    }

    func selectFolder(_ id: UUID) {
        guard project.songs.contains(where: { $0.id == id }) else { return }
        selectedFolderID = id
        project.activeSongID = id
        selectedCueIDs.removeAll()
        selectedClipID = nil
        verticalScrollOffset = 0
        engine.selectFolder(id: id)
        refreshTransport()
        markDirty()
    }

    func addFolder() {
        let index = project.songs.count + 1
        let folder = Folder(name: "\(Loc.t("song.defaultName")) \(index)")
        project.songs.append(folder)
        selectedFolderID = folder.id
        project.activeSongID = folder.id
        // Đổi Bài = đổi context: bỏ selection cũ để Inspector không giữ đối tượng
        // của Bài trước (id không tồn tại trong Bài mới nên nội dung sẽ trống,
        // nhưng để id rác trong selection là state bẩn).
        selectedCueIDs.removeAll()
        selectedClipID = nil
        verticalScrollOffset = 0
        engine.setProject(project, resetTransport: false)
        engine.selectFolder(id: folder.id)
        markDirty()
    }

    func duplicateFolder(_ id: UUID) {
        guard let source = project.folder(withID: id) else { return }
        var copy = source
        copy.id = UUID()
        copy.name = source.name + " copy"
        // Placement/audio clip là instance mới: không chia sẻ ID với Bài gốc.
        let cueMap = Dictionary(uniqueKeysWithValues: source.cues.map { ($0.id, UUID()) })
        copy.cues = source.cues.map { cue in
            var newCue = cue
            newCue.id = cueMap[cue.id] ?? UUID()
            return newCue
        }
        copy.placements = source.placements.compactMap { placement in
            guard let newCueID = cueMap[placement.cueID] else { return nil }
            var newPlacement = placement
            newPlacement.id = UUID()
            newPlacement.cueID = newCueID
            return newPlacement
        }
        copy.audioClips = source.audioClips.map { clip in
            var newClip = clip
            newClip.id = UUID()
            return newClip
        }
        project.songs.append(copy)
        markDirty()
    }

    func deleteFolder(_ id: UUID) {
        // Không xoá file trong Library.
        undoHistories.removeValue(forKey: id)
        project.removeFolder(id: id)
        if selectedFolderID == id {
            selectedFolderID = project.activeSongID
            engine.selectFolder(id: selectedFolderID ?? id)
        }
        markDirty()
    }

    func toggleFolderVisibility(_ id: UUID) {
        guard let index = project.songs.firstIndex(where: { $0.id == id }) else { return }
        project.songs[index].isHidden.toggle()
        markDirty()
    }

    // MARK: - Ghi thay đổi Bài

    /// Mọi thay đổi nội dung Bài đều qua đây: một undo step + autosave debounce.
    ///
    /// Trong lúc kéo (interactionSnapshot != nil) KHÔNG ghi undo mỗi lần di chuột —
    /// nếu không một cú kéo sẽ tạo hàng trăm bước hoàn tác.
    func commitFolder(_ folder: Folder, label: String) {
        guard folder.id == activeFolderID else { return }
        if interactionSnapshot == nil, let previous = activeFolder {
            undoHistory(for: previous.id).record(previous, label: label)
        }
        project.updateFolder(folder)
        engine.updateActiveFolder(folder)
        ensureRecLane(folderID: folder.id)
        contentRevision &+= 1
        markDirty()
    }

    var activeFolderID: UUID? {
        selectedFolderID ?? project.activeSongID
    }

    func ensureRecLane(folderID: UUID) {
        guard let index = project.songs.firstIndex(where: { $0.id == folderID }) else { return }
        if project.songs[index].recLaneID == nil {
            project.songs[index].recLaneID = project.songs[index].lanes.first { $0.kind == .record }?.id
        }
    }

    func undoHistory(for folderID: UUID) -> UndoHistory {
        if let existing = undoHistories[folderID] { return existing }
        let history = UndoHistory()
        undoHistories[folderID] = history
        return history
    }

    var canUndo: Bool { activeFolderID.map { undoHistory(for: $0).canUndo } ?? false }
    var canRedo: Bool { activeFolderID.map { undoHistory(for: $0).canRedo } ?? false }
    var undoTitle: String? { activeFolderID.flatMap { undoHistory(for: $0).undoLabel } }

    func undo() {
        guard let folder = activeFolder else { return }
        guard let entry = undoHistory(for: folder.id).undo(current: folder) else { return }
        project.updateFolder(entry.folder)
        engine.updateActiveFolder(entry.folder)
        refreshTransport()
        markDirty()
    }

    func redo() {
        guard let folder = activeFolder else { return }
        guard let entry = undoHistory(for: folder.id).redo(current: folder) else { return }
        project.updateFolder(entry.folder)
        engine.updateActiveFolder(entry.folder)
        refreshTransport()
        markDirty()
    }

}

// MARK: - Lane

extension AppModel {

    /// Thêm lane mới cùng loại ngay sau lane cuối của loại đó.
    @discardableResult
    func addLane(kind: LaneKind) -> Lane? {
        guard var folder = activeFolder else { return nil }
        guard let lane = folder.addLane(kind: kind) else { return nil }
        commitFolder(folder, label: Loc.t("undo.addLane"))
        selectedLaneID = lane.id
        return lane
    }

    /// Xoá lane cùng dữ liệu nằm trên lane (chỉ trong timeline).
    func removeLane(id: UUID) {
        guard var folder = activeFolder else { return }
        guard folder.canRemoveLane(id: id) else {
            statusMessage = Loc.t("lane.cannotRemoveLast")
            return
        }
        guard folder.removeLane(id: id) else { return }
        if selectedLaneID == id { selectedLaneID = nil }
        commitFolder(folder, label: Loc.t("undo.removeLane"))
        refreshTransport()
    }

    /// Bật/tắt khoá lane. Khoá chỉ chặn SỬA; xem và phát vẫn bình thường.
    func toggleLaneLock(id: UUID) {
        guard var folder = activeFolder, let lane = folder.lane(withID: id) else { return }
        folder.setLaneLocked(id: id, locked: !lane.isLocked)
        commitFolder(folder, label: Loc.t("undo.lockLane"))
    }

    /// Mở hộp thoại xác nhận xoá lane. Không xoá ngay.
    func requestRemoveLane(id: UUID) {
        guard let folder = activeFolder, folder.lane(withID: id) != nil else { return }
        guard folder.canRemoveLane(id: id) else {
            statusMessage = Loc.t("lane.cannotRemoveLast")
            return
        }
        pendingLaneDeletionID = id
    }

    /// Tạo cue TRỐNG tại đúng frame dưới con trỏ.
    ///
    /// Address rỗng nên `sendCue` bỏ qua — cue trống không bao giờ bắn OSC sai.
    /// Dùng để đặt chỗ trước rồi điền address/args trong Inspector.
    /// Duration mặc định 3 giây THEO TIMELINE (quy ra frame theo fps, không theo zoom).
    @discardableResult
    func createEmptyCue(atFrame frame: Int, laneName: String) -> UUID? {
        guard var folder = activeFolder else { return nil }
        guard let lane = folder.lane(named: laneName) else { return nil }
        guard !lane.isLocked else {
            statusMessage = Loc.t("lane.lockedHint")
            return nil
        }
        let definition = CueDefinition(
            name: Loc.t("cue.emptyName"),
            address: "",
            args: [],
            mode: .trigger
        )
        folder.cues.append(definition)
        let placement = CuePlacement(
            cueID: definition.id,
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

    /// Số liệu để hiện trong hộp thoại xác nhận xoá lane.
    func laneDeletionSummary(id: UUID) -> (cueCount: Int, clipCount: Int)? {
        guard let folder = activeFolder, folder.lane(withID: id) != nil else { return nil }
        return (folder.cueCount(onLaneID: id), folder.clipCount(onLaneID: id))
    }

    func isLaneLocked(_ id: UUID) -> Bool {
        activeFolder?.isLaneLocked(id: id) ?? false
    }
}

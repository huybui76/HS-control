import Foundation
import HSControlCore

/// Clipboard cho cue và audio.
///
/// Audio copy KHÔNG copy file vật lý: chỉ giữ (songID, sourceStart, sourceEnd, type).
/// Paste tạo instance mới với UUID mới, dùng lại file Library.
struct AudioClipboardItem: Sendable {
    var songID: UUID
    var sourceStart: Double
    var sourceEnd: Double
    var type: AudioClipType
    var volume: Double
    var fadeIn: Double
    var fadeOut: Double
    var offsetFromAnchor: Double
}

struct CueClipboardItem: Sendable {
    var definition: CueDefinition
    var durationFrames: Int
    var laneName: String
    var relativeFrame: Int
}

extension AppModel {

    // MARK: - Select all

    func selectAllCues() {
        guard let folder = activeFolder else { return }
        selectedCueIDs = Set(folder.placements.map(\.id))
        selectedClipID = nil
    }

    // MARK: - Copy

    func copySelection() {
        guard let folder = activeFolder else { return }
        audioClipboard = []
        cueClipboard = []

        if let clipID = selectedClipID,
           let clip = folder.audioClips.first(where: { $0.id == clipID }) {
            audioClipboard = [AudioClipboardItem(
                songID: clip.songID,
                sourceStart: clip.sourceStart,
                sourceEnd: clip.sourceEnd,
                type: clip.type,
                volume: clip.volume,
                fadeIn: clip.fadeIn,
                fadeOut: clip.fadeOut,
                offsetFromAnchor: clip.timelineStart
            )]
            return
        }

        let selected = folder.placements.filter { selectedCueIDs.contains($0.id) }
        guard !selected.isEmpty else { return }
        let anchor = selected.map(\.frame).min() ?? 0
        cueClipboard = selected.compactMap { placement in
            guard let definition = folder.cue(withID: placement.cueID) else { return nil }
            return CueClipboardItem(
                definition: definition,
                durationFrames: placement.durationFrames,
                laneName: placement.laneName,
                relativeFrame: placement.frame - anchor
            )
        }
    }

    func cutSelection() {
        copySelection()
        deleteSelection()
    }

    // MARK: - Paste

    /// Paste vào Bài hiện tại. Cho phép paste giữa các Bài vì clipboard là app-level.
    func pasteSelection() {
        guard var folder = activeFolder else { return }
        let anchorFrame = Int(transport.frame.rounded())

        if !audioClipboard.isEmpty {
            let anchorSeconds = transport.seconds
            for item in audioClipboard {
                let clip = AudioClip(
                    songID: item.songID,
                    laneID: defaultAudioLaneID(in: folder),
                    type: item.type,
                    timelineStart: max(0, anchorSeconds + item.offsetFromAnchor),
                    sourceStart: item.sourceStart,
                    sourceEnd: item.sourceEnd,
                    volume: item.volume,
                    fadeIn: item.fadeIn,
                    fadeOut: item.fadeOut
                )
                folder.audioClips.append(clip)
            }
            commitFolder(folder, label: Loc.t("undo.pasteClip"))
            return
        }

        guard !cueClipboard.isEmpty else { return }
        for item in cueClipboard {
            var definition = item.definition
            definition.id = UUID()
            folder.cues.append(definition)
            folder.placements.append(CuePlacement(
                cueID: definition.id,
                frame: max(0, anchorFrame + item.relativeFrame),
                durationFrames: item.durationFrames,
                laneName: item.laneName
            ))
        }
        commitFolder(folder, label: Loc.t("undo.pasteCue"))
    }

    func duplicateSelection() {
        copySelection()
        pasteSelection()
    }

    private func defaultAudioLaneID(in folder: Folder) -> UUID {
        if let selected = folder.audioClips.first(where: { $0.id == selectedClipID }) {
            return selected.laneID
        }
        return folder.lanes.first { $0.kind == .audio }?.id ?? folder.lanes.first?.id ?? UUID()
    }
}

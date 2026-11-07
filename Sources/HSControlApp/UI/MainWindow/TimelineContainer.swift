import AppKit
import SwiftUI
import HSControlCore

/// Bọc TimelineView cho SwiftUI.
///
/// Quan trọng: playhead được cập nhật trong `updateNSView` bằng cách đọc model 60 Hz,
/// nhưng chỉ chạm CALayer — KHÔNG gọi `needsDisplay`, nên 5000 cue không redraw theo playhead.
struct TimelineContainer: NSViewRepresentable {
    @Environment(AppModel.self) private var model

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.autoresizesSubviews = true

        // documentView phải có kích thước thật, nếu frame = .zero thì NSView không vẽ gì.
        let view = TimelineView(frame: scrollView.contentView.bounds)
        view.autoresizingMask = [.width, .height]
        scrollView.documentView = view
        context.coordinator.attach(view: view)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let view = scrollView.documentView as? TimelineView else { return }
        context.coordinator.sync(view: view, model: model)
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.detach()
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator {
        private let model: AppModel
        private weak var view: TimelineView?
        private var lastSignature: String = ""
        private var lastPlayheadFrame: Double = -1
        private var lastViewStart: CGFloat = -1
        private var lastPixelsPerSecond: CGFloat = -1
        private var lastFolderRevision = 0

        init(model: AppModel) {
            self.model = model
        }

        func attach(view: TimelineView) {
            self.view = view
            view.onSelectCue = { [weak self] id, additive in
                self?.model.selectCue(id, additive: additive)
            }
            view.onSelectClip = { [weak self] id in
                self?.model.selectClip(id)
            }
            view.onClearSelection = { [weak self] in
                self?.model.clearSelection()
            }
            view.onSeek = { [weak self] frame in
                self?.model.seek(toFrame: frame.rounded())
            }
            view.onBeginDrag = { [weak self] label in
                self?.model.beginInteraction(label)
            }
            view.onEndDrag = { [weak self] in
                self?.model.endInteraction()
            }
            view.onMoveCue = { [weak self] id, frame in
                self?.model.updateCuePlacement(id, frame: frame)
            }
            view.onMoveSelectedCues = { [weak self] delta in
                self?.model.moveSelectedCues(by: delta)
            }
            view.onMoveClip = { [weak self] id, seconds in
                self?.model.moveClip(id, toTimelineSeconds: seconds)
            }
            view.onTrimClip = { [weak self] id, start, end in
                self?.model.trimClip(id, newSourceStart: start, newSourceEnd: end)
            }
            view.onCutAtFrame = { [weak self] frame in
                self?.cutAtPlayhead(frame: frame)
            }
            view.onViewportChange = { [weak self] seconds, pixelsPerSecond in
                guard let self else { return }
                self.model.viewStartSeconds = seconds
                self.model.timelinePixelsPerSecond = pixelsPerSecond
            }
            view.onToggleLaneLock = { [weak self] laneID in
                self?.model.toggleLaneLock(id: laneID)
            }
            view.onRequestRemoveLane = { [weak self] laneID in
                self?.model.requestRemoveLane(id: laneID)
            }
            view.onCreateEmptyCue = { [weak self] frame, laneName in
                self?.model.createEmptyCue(atFrame: frame, laneName: laneName)
            }
            view.onContextAction = { [weak self] action in
                guard let self else { return }
                switch action {
                case .copy: self.model.copySelection()
                case .cut: self.model.cutSelection()
                case .paste: self.model.pasteSelection()
                case .duplicate: self.model.duplicateSelection()
                case .delete: self.model.deleteSelection()
                }
            }
            view.onDropSongs = { [weak self] songIDs, seconds, laneID in
                guard let self else { return }
                for songID in songIDs {
                    self.model.addAudioClip(songID: songID, laneID: laneID, atTimelineSeconds: seconds)
                }
            }
            view.rebuildRows()
        }

        func detach() {
            view = nil
        }

        private func cutAtPlayhead(frame: Int) {
            guard let folder = model.activeFolder else { return }
            if let clipID = model.selectedClipID, model.cutClip(clipID, atFrame: frame) { return }
            if let clip = folder.audioClips.first(where: { $0.isActive(atTimelineSeconds: Double(frame) / model.transport.fps.value) }) {
                model.cutClip(clip.id, atFrame: frame)
                return
            }
            if let cueID = model.selectedCueIDs.first {
                model.cutCue(cueID, atFrame: frame)
            }
        }

        func sync(view: TimelineView, model: AppModel) {
            let folder = model.activeFolder
            let fps = model.transport.fps

            // Chỉ rebuild nội dung khi dữ liệu/zoom/scroll thật sự đổi.
            let signature = Self.signature(folder: folder, fps: fps, model: model)
            let dataChanged = signature != lastSignature
            let viewportChanged = model.viewStartSeconds != Double(lastViewStart)
                || model.timelinePixelsPerSecond != Double(lastPixelsPerSecond)

            if dataChanged {
                lastSignature = signature
                view.folder = folder
                view.songLookup = Dictionary(model.project.library.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                view.selectedCueIDs = model.selectedCueIDs
                view.selectedClipID = model.selectedClipID
                view.rowHeight = CGFloat(model.rowHeight)
                view.tool = model.timelineTool
                view.rebuildRows()
                ensurePeaks(for: folder, model: model)
            }

            if dataChanged || viewportChanged {
                view.fps = fps
                view.pixelsPerSecond = CGFloat(model.timelinePixelsPerSecond)
                view.viewStartSeconds = CGFloat(model.viewStartSeconds)
                view.peaks = model.peaksSnapshot()
                lastViewStart = CGFloat(model.viewStartSeconds)
                lastPixelsPerSecond = CGFloat(model.timelinePixelsPerSecond)
                view.needsLayout = true
                view.needsDisplay = true
            }

            // Playhead: chỉ CALayer, không redraw nội dung.
            let frame = model.transport.frame
            if frame != lastPlayheadFrame {
                lastPlayheadFrame = frame
                view.setPlayhead(frame: frame)
            }

            // Follow: cuộn viewport khi playhead ra khỏi vùng nhìn.
            if model.followPlayhead, model.transport.isPlaying {
                let seconds = frame / fps.value
                let visibleSpan = Double(view.contentWidth / CGFloat(model.timelinePixelsPerSecond))
                if seconds > Double(model.viewStartSeconds) + visibleSpan * 0.85 {
                    model.viewStartSeconds = max(0, seconds - visibleSpan * 0.15)
                }
            }
        }

        private func ensurePeaks(for folder: Folder?, model: AppModel) {
            guard let folder else { return }
            for clip in folder.audioClips {
                guard model.peaksSnapshot()[clip.songID] == nil,
                      let url = model.cachedSongURL(clip.songID) else { continue }
                model.waveformStore.generate(songID: clip.songID, url: url) { levels in
                    Task { @MainActor in
                        model.storePeaks(levels, for: clip.songID)
                    }
                }
            }
        }

        private static func signature(folder: Folder?, fps: FPS, model: AppModel) -> String {
            guard let folder else { return "empty" }
            // O(1): dựa trên revision tăng khi nội dung đổi, thay vì hash 5000 cue mỗi frame.
            var hasher = Hasher()
            hasher.combine(model.contentRevision)
            hasher.combine(model.peakRevision)
            hasher.combine(folder.id)
            hasher.combine(fps)
            hasher.combine(model.rowHeight)
            hasher.combine(model.selectedCueIDs)
            hasher.combine(model.selectedClipID)
            hasher.combine(model.timelineTool)
            return String(hasher.finalize())
        }
    }
}

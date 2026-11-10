import SwiftUI
import AppKit
import UniformTypeIdentifiers
import HSControlCore

/// Cột trái theo workflow HS TIMECODE: Bài / Nhạc / Lưu / Mở.
///
/// `Bài` là nơi quản lý show (mỗi Bài một context độc lập, expander hiện cue của
/// chính Bài đó). `Nhạc` là Library audio dùng chung. `Lưu`/`Mở` là thao tác project.
struct LeftPanel: View {
    @Environment(AppModel.self) private var model
    @State private var section: Section = .songs

    enum Section: String, CaseIterable, Identifiable {
        case songs, library, save, open
        var id: String { rawValue }

        var title: String {
            switch self {
            case .songs: return Loc.t("left.songs")
            case .library: return Loc.t("left.library")
            case .save: return Loc.t("left.save")
            case .open: return Loc.t("left.open")
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $section) {
                ForEach(Section.allCases) { value in
                    Text(value.title).tag(value)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 8)
            .padding(.vertical, 7)

            Divider().overlay(Theme.line)

            switch section {
            case .songs: SongList()
            case .library: SongLibrary()
            case .save: ProjectActionsPanel(mode: .save)
            case .open: ProjectActionsPanel(mode: .open)
            }
        }
        .background(Theme.panel)
    }
}

// MARK: - Lưu / Mở

/// Panel thao tác project. Không tự động lưu/mở khi vừa chuyển tab —
/// người vận hành phải bấm nút, tránh ghi đè ngoài ý muốn.
private struct ProjectActionsPanel: View {
    @Environment(AppModel.self) private var model
    let mode: Mode

    enum Mode { case save, open }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(mode == .save ? Loc.t("left.saveTitle") : Loc.t("left.openTitle"))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.dim)
                .textCase(.uppercase)
                .tracking(0.7)

            Text(model.documentURL?.path ?? Loc.t("left.unsaved"))
                .font(Theme.monoSmall)
                .foregroundStyle(model.documentURL == nil ? Theme.dim : Theme.text)
                .lineLimit(2)
                .truncationMode(.middle)

            if mode == .save {
                actionButton(Loc.t("menu.save"), "square.and.arrow.down") {
                    ProjectFileActions.save(model)
                }
                actionButton(Loc.t("menu.saveAs"), "square.and.arrow.down.on.square") {
                    ProjectFileActions.saveAs(model)
                }
            } else {
                actionButton(Loc.t("menu.open"), "folder") {
                    ProjectFileActions.open(model)
                }
                actionButton(Loc.t("menu.newProject"), "doc.badge.plus") {
                    ProjectFileActions.newProject(model)
                }
            }

            Spacer()
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func actionButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(Theme.monoSmall)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Theme.panel2)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Bài

private struct SongList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            // Hàng thao tác TRÊN danh sách Bài: + Cue (template trong Bài đang chọn)
            // và + Bài (session độc lập mới). Không dialog bắt buộc.
            HStack(spacing: 6) {
                compactButton(Loc.t("cue.addTemplate"), "plus", help: Loc.t("cue.addTemplateHelp")) {
                    model.addCueTemplate()
                }
                .disabled(model.activeFolder == nil)

                compactButton(Loc.t("song.add"), "rectangle.stack.badge.plus", help: Loc.t("song.addHelp")) {
                    model.addFolder()
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)

            // Lọc cue theo tên/address — vẫn dùng `cueSearch` như bản trước khi redesign.
            TextField(Loc.t("cue.search"), text: Binding(
                get: { model.cueSearch },
                set: { model.cueSearch = $0 }
            ))
            .textFieldStyle(.plain)
            .font(Theme.monoSmall)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Theme.panel2)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .padding(.horizontal, 8)
            .padding(.bottom, 6)

            Divider().overlay(Theme.line)

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.project.songs) { folder in
                        SongRow(folder: folder, isActive: folder.id == model.activeFolderID)
                    }
                }
                .padding(6)
            }

            Divider().overlay(Theme.line)

            HStack(spacing: 6) {
                Button {
                    if let id = model.activeFolderID { model.duplicateFolder(id) }
                } label: {
                    Image(systemName: "plus.square.on.square")
                }
                .help(Loc.t("song.duplicate"))

                Button {
                    if let id = model.activeFolderID { model.deleteFolder(id) }
                } label: {
                    Image(systemName: "trash")
                }
                .help(Loc.t("song.delete"))

                Spacer()
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))
            .padding(8)
        }
    }

    private func compactButton(
        _ title: String,
        _ icon: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 9, weight: .bold))
                Text(title).font(Theme.monoSmall).lineLimit(1)
            }
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Theme.panel2)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.line, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct SongRow: View {
    @Environment(AppModel.self) private var model
    let folder: Folder
    let isActive: Bool

    private var isExpanded: Bool { model.expandedFolderIDs.contains(folder.id) }

    private var filteredTemplates: [CueDefinition] {
        let all = model.cueTemplates(in: folder)
        let query = model.cueSearch.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.name.lowercased().contains(query) || $0.address.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: 5) {
                // Tam giác mở/đóng: mở danh sách cue CỦA CHÍNH Bài này.
                Button {
                    model.toggleFolderExpanded(folder.id)
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Theme.dim)
                        .frame(width: 10)
                }
                .buttonStyle(.borderless)

                Button {
                    model.toggleFolderVisibility(folder.id)
                } label: {
                    Image(systemName: folder.isHidden ? "eye.slash" : "eye")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.dim)
                }
                .buttonStyle(.borderless)

                Circle()
                    .fill(Color(hex: folder.color))
                    .frame(width: 6, height: 6)

                Text(folder.name)
                    .font(Theme.mono)
                    .foregroundStyle(isActive ? Theme.text : Theme.dim)
                    .lineLimit(1)

                Spacer()

                Text("\(model.cueTemplates(in: folder).count)")
                    .font(Theme.monoSmall)
                    .foregroundStyle(Theme.dim)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(isActive ? Theme.panel2 : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
            .contentShape(Rectangle())
            .onTapGesture {
                model.selectFolder(folder.id)
                if !isExpanded { model.toggleFolderExpanded(folder.id) }
            }

            if isExpanded {
                // Chỉ cue template thuộc đúng Bài này. Instance trên timeline không hiện
                // ở đây (chúng có templateID) để danh sách không phình theo số bản sao.
                ForEach(filteredTemplates) { cue in
                    CueTemplateRow(cue: cue, folderID: folder.id)
                }
                if filteredTemplates.isEmpty {
                    Text(Loc.t("cue.noneInSong"))
                        .font(Theme.monoSmall)
                        .foregroundStyle(Theme.dim)
                        .padding(.leading, 24)
                        .padding(.vertical, 3)
                }
            }
        }
    }
}

/// Một dòng template cue trong danh sách Bài. Kéo được vào V lane để tạo instance.
private struct CueTemplateRow: View {
    @Environment(AppModel.self) private var model
    let cue: CueDefinition
    let folderID: UUID

    @State private var draftName = ""

    /// Rename có thể bắt đầu từ double-click trên timeline -> model là nguồn sự thật.
    private var isRenaming: Bool { model.renamingCueID == cue.id }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "square.on.square.dashed")
                .font(.system(size: 8))
                .foregroundStyle(Theme.dim)

            if isRenaming {
                TextField("", text: $draftName)
                    .textFieldStyle(.plain)
                    .font(Theme.mono)
                    .onSubmit(commitRename)
                    .onExitCommand { model.renamingCueID = nil }
                    .onAppear { draftName = cue.name }
            } else {
                Text(cue.name)
                    .font(Theme.mono)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { beginRename() }
            }

            Spacer()

            Text(cue.address.isEmpty ? Loc.t("cue.noAddress") : cue.address)
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.dim)
                .lineLimit(1)
        }
        .padding(.leading, 24)
        .padding(.trailing, 8)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onDrag {
            // Payload nội bộ: timeline đọc "cue:<uuid>" và tạo instance mới.
            TimelineDragItem.makeProvider(TimelineView.cuePayload(cue.id))
        }
        .contextMenu {
            Button(Loc.t("cue.rename")) { beginRename() }
        }
        .help(Loc.t("cue.dragHint"))
    }

    private func beginRename() {
        draftName = cue.name
        model.renamingCueID = cue.id
    }

    private func commitRename() {
        model.renameCue(definitionID: cue.id, to: draftName)
        model.renamingCueID = nil
    }
}

// MARK: - Library

private struct SongLibrary: View {
    @Environment(AppModel.self) private var model
    @State private var previewSongID: UUID?

    var body: some View {
        VStack(spacing: 0) {
            TextField(Loc.t("library.search"), text: Binding(
                get: { model.songSearch },
                set: { model.songSearch = $0 }
            ))
            .textFieldStyle(.plain)
            .font(Theme.mono)
            .padding(6)
            .background(Theme.panel2)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
            .padding(6)

            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(filteredSongs) { song in
                        LibraryRow(song: song, isPreviewing: previewSongID == song.id)
                    }
                }
                .padding(4)
            }

            Divider().overlay(Theme.line)

            Button {
                importFiles()
            } label: {
                Label(Loc.t("library.import"), systemImage: "square.and.arrow.down")
                    .font(Theme.monoSmall)
            }
            .buttonStyle(.borderless)
            .padding(8)
        }
    }

    private var filteredSongs: [Song] {
        let query = model.songSearch.trimmingCharacters(in: .whitespaces).lowercased()
        let sorted = model.project.library.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        guard !query.isEmpty else { return sorted }
        return sorted.filter { $0.name.lowercased().contains(query) }
    }

    private func importFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.audio]
        if panel.runModal() == .OK {
            model.importSongs(urls: panel.urls)
        }
    }
}

private struct LibraryRow: View {
    @Environment(AppModel.self) private var model
    let song: Song
    let isPreviewing: Bool

    var body: some View {
        HStack(spacing: 6) {
            Button {
                preview()
            } label: {
                Image(systemName: isPreviewing ? "pause.fill" : "play.fill")
                    .font(.system(size: 9))
            }
            .buttonStyle(.borderless)
            .help(Loc.t("library.preview"))

            Button {
                model.seek(toFrame: 0)
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 9))
            }
            .buttonStyle(.borderless)
            .help(Loc.t("library.restart"))

            Text(song.name)
                .font(Theme.mono)
                .foregroundStyle(Theme.text)
                .lineLimit(1)

            Spacer()

            Text(formattedDuration)
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.dim)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onDrag {
            // Payload nội bộ "song:<uuid>": timeline chỉ nhận khi thả vào A lane.
            TimelineDragItem.makeProvider(TimelineView.songPayload(song.id))
        }
        .contextMenu {
            Button(Loc.t("library.addToTimeline")) {
                addToTimeline()
            }
            Divider()
            Button(Loc.t("library.remove"), role: .destructive) {
                model.removeSong(song.id)
            }
        }
    }

    private var formattedDuration: String {
        let total = Int(song.duration.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func preview() {
        // Preview chỉ seek tới clip đầu tiên dùng file này trên timeline Bài hiện tại.
        guard let folder = model.activeFolder,
              let clip = folder.audioClips.first(where: { $0.songID == song.id }) else { return }
        model.seek(toFrame: clip.timelineStart * model.transport.fps.value)
        model.togglePlay()
    }

    private func addToTimeline() {
        guard let folder = model.activeFolder,
              let lane = folder.lanes.first(where: { $0.kind == .audio }) else { return }
        model.addAudioClip(
            songID: song.id,
            laneID: lane.id,
            atTimelineSeconds: model.transport.seconds
        )
    }
}

import SwiftUI
import HSControlCore

/// Cột trái: Bài / Cue / Library.
struct LeftPanel: View {
    @Environment(AppModel.self) private var model
    @State private var section: Section = .songs

    enum Section: String, CaseIterable {
        case songs, cues, library
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $section) {
                Text(Loc.t("left.songs")).tag(Section.songs)
                Text(Loc.t("left.cues")).tag(Section.cues)
                Text(Loc.t("left.library")).tag(Section.library)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)

            Divider().overlay(Theme.line)

            switch section {
            case .songs: SongList()
            case .cues: CueList()
            case .library: SongLibrary()
            }
        }
        .background(Theme.panel)
    }
}

// MARK: - Bài

private struct SongList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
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
                    model.addFolder()
                } label: {
                    Image(systemName: "plus")
                }
                .help(Loc.t("song.add"))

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
}

private struct SongRow: View {
    @Environment(AppModel.self) private var model
    let folder: Folder
    let isActive: Bool

    var body: some View {
        HStack(spacing: 6) {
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

            Text("\(folder.placements.count)")
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.dim)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(isActive ? Theme.panel2 : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
        .contentShape(Rectangle())
        .onTapGesture { model.selectFolder(folder.id) }
    }
}

// MARK: - Cue list

private struct CueList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            TextField(Loc.t("cue.search"), text: Binding(
                get: { model.cueSearch },
                set: { model.cueSearch = $0 }
            ))
            .textFieldStyle(.plain)
            .font(Theme.mono)
            .padding(6)
            .background(Theme.panel2)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
            .padding(6)

            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(filteredCues) { cue in
                        CueRow(cue: cue, isSelected: model.selectedCueIDs.contains(cue.placement.id))
                    }
                }
                .padding(4)
            }
        }
    }

    private var filteredCues: [FlatCue] {
        guard let folder = model.activeFolder else { return [] }
        let all = folder.flattenedCues()
        let query = model.cueSearch.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.definition.name.lowercased().contains(query)
                || $0.definition.address.lowercased().contains(query)
        }
    }
}

private struct CueRow: View {
    @Environment(AppModel.self) private var model
    let cue: FlatCue
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(FrameMath.timecodeString(frame: Double(cue.placement.frame), fps: model.transport.fps))
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.dim)
                .frame(width: 90, alignment: .leading)

            Image(systemName: modeIcon)
                .font(.system(size: 9))
                .foregroundStyle(modeColor)

            Text(cue.definition.name)
                .font(Theme.mono)
                .foregroundStyle(Theme.text)
                .lineLimit(1)

            Spacer()

            Text(cue.placement.laneName)
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.dim)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(isSelected ? Theme.panel2 : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .contentShape(Rectangle())
        .onTapGesture { model.selectCue(cue.placement.id, additive: false) }
        .onTapGesture(count: 2) { model.seek(toFrame: Double(cue.placement.frame)) }
    }

    private var modeIcon: String {
        switch cue.definition.mode {
        case .trigger: return "bolt.fill"
        case .piano: return "pianokeys"
        case .float: return "waveform.path"
        }
    }

    private var modeColor: Color {
        switch cue.definition.mode {
        case .trigger: return Theme.accent
        case .piano: return Theme.blue
        case .float: return Theme.yellow
        }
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

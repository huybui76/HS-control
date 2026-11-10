import SwiftUI
import AppKit
import HSControlCore

/// Cửa sổ chính: Topbar / (Bài + Cue + Library) | Timeline | Inspector, và panel phải 3 tab.
struct MainWindow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            TopBar()
            Divider().overlay(Theme.line)
            HSplitView {
                LeftPanel()
                    .frame(minWidth: 240, idealWidth: 268, maxWidth: 360)
                VStack(spacing: 0) {
                    // Hierarchy giống HS TIMECODE: HIỆN TẠI / NEXT / CÒN LẠI ở trên cùng.
                    TimelineHeader()
                    Divider().overlay(Theme.line)
                    TransportBar()
                    Divider().overlay(Theme.line)
                    // Thanh thao tác timeline + thêm lane, nằm NGOÀI vùng cuộn timeline.
                    LaneToolbar()
                    Divider().overlay(Theme.line)
                    TimelineContainer()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider().overlay(Theme.line)
                    InspectorPanel()
                        .frame(height: 196)
                }
                .frame(minWidth: 520)
                RightPanel()
                    .frame(minWidth: 300, idealWidth: 340, maxWidth: 460)
            }
            .background(Theme.bg)
        }
        .background(Theme.bg)
        .foregroundStyle(Theme.text)
        // Control hệ thống (stepper, slider, picker) lấy màu nhấn của app thay vì xanh mặc định.
        .tint(Theme.accent)
        .sheet(isPresented: Binding(
            get: { model.converterVisible },
            set: { model.converterVisible = $0 }
        )) {
            ConverterSheet()
                .environment(model)
        }
    }
}

// MARK: - Topbar

struct TopBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 14) {
            Text("HS CONTROL")
                .font(.system(size: 13, weight: .heavy, design: .monospaced))
                .foregroundStyle(Theme.accent)

            Divider().frame(height: 18).overlay(Theme.line)

            Text(model.documentURL?.deletingPathExtension().lastPathComponent ?? Loc.t("app.untitled"))
                .font(Theme.mono)
                .foregroundStyle(Theme.dim)
                .lineLimit(1)
                .frame(maxWidth: 200, alignment: .leading)

            Spacer(minLength: 8)

            FPSControl()
            ZoomControl()
            LaneHeightControl()
            MasterVolumeControl()

            Spacer(minLength: 8)

            Button {
                SmallWindowController.shared.show(model: model)
            } label: {
                Label(Loc.t("topbar.small"), systemImage: "rectangle.on.rectangle")
                    .font(Theme.monoSmall)
            }
            .buttonStyle(.borderless)
            .help(Loc.t("topbar.smallHelp"))

            Button {
                model.converterVisible.toggle()
            } label: {
                Label(Loc.t("topbar.convert"), systemImage: "waveform.badge.arrow.trianglehead.clockwise")
                    .font(Theme.monoSmall)
            }
            .buttonStyle(.borderless)
            .help(Loc.t("topbar.convertHelp"))

            SettingsMenu()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Theme.panel)
    }
}

private struct FPSControl: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 4) {
            Text("FPS").font(Theme.monoSmall).foregroundStyle(Theme.dim)
            Picker("", selection: Binding(
                get: { model.transport.fps },
                set: { model.setFPS($0) }
            )) {
                ForEach(FPS.allCases) { fps in
                    Text("\(fps.rawValue)").tag(fps)
                }
            }
            .labelsHidden()
            .frame(width: 66)
        }
    }
}

private struct ZoomControl: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "minus.magnifyingglass").font(.system(size: 10)).foregroundStyle(Theme.dim)
            Slider(value: Binding(
                get: { model.zoomSlider },
                set: { model.setZoomSlider($0) }
            ), in: 0...1)
            .frame(width: 90)
            Image(systemName: "plus.magnifyingglass").font(.system(size: 10)).foregroundStyle(Theme.dim)
            Button {
                model.resetZoom()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 10))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.dim)
            .help(Loc.t("topbar.resetZoomHelp"))
            .accessibilityLabel(Loc.t("menu.resetZoom"))
        }
    }
}

private struct LaneHeightControl: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 4) {
            Text("ROW").font(Theme.monoSmall).foregroundStyle(Theme.dim)
            Slider(value: Binding(
                get: { model.rowHeight },
                set: { model.rowHeight = $0 }
            ), in: 24...96)
            .frame(width: 70)
        }
    }
}

private struct MasterVolumeControl: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: model.project.settings.masterVolume > 0.01 ? "speaker.wave.2.fill" : "speaker.slash.fill")
                .font(.system(size: 10))
                .foregroundStyle(Theme.dim)
            Slider(value: Binding(
                get: { model.project.settings.masterVolume },
                set: { model.setMasterVolume($0) }
            ), in: 0...1)
            .frame(width: 84)
        }
    }
}

private struct SettingsMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            Section(Loc.t("settings.playback")) {
                Picker(Loc.t("settings.endMode"), selection: Binding(
                    get: { model.project.settings.playbackEndMode },
                    set: { model.setPlaybackEndMode($0) }
                )) {
                    ForEach(PlaybackEndMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                Toggle(Loc.t("settings.loop"), isOn: Binding(
                    get: { model.loop },
                    set: { _ in model.toggleLoop() }
                ))
                Toggle(Loc.t("settings.smpte"), isOn: Binding(
                    get: { model.project.settings.smpteInput },
                    set: { model.setSMPTEInput($0) }
                ))
            }
            Section(Loc.t("settings.ui")) {
                Picker(Loc.t("settings.language"), selection: Binding(
                    get: { model.language },
                    set: { model.setLanguage($0) }
                )) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                .labelsHidden()
            }
            Section(Loc.t("settings.midi")) {
                Text(model.midiDevices.isEmpty ? Loc.t("midi.noDevices") : model.midiDevices.map(\.name).joined(separator: ", "))
                Toggle(Loc.t("midi.bounce"), isOn: Binding(
                    get: { model.midiBounce },
                    set: { model.midiBounce = $0 }
                ))
            }
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 12))
        }
        .menuStyle(.borderlessButton)
        .frame(width: 26)
    }
}

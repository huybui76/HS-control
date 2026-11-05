import SwiftUI
import AppKit
import HSControlCore

/// Sheet chuyển nhạc bằng ffmpeg: chọn file, format, sample rate, channels, bitrate, thư mục ra.
struct ConverterSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var converter = model.converter

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(Loc.t("topbar.convert"))
                    .font(.system(size: 14, weight: .bold))
                Spacer()
                Button {
                    converter.addFiles(pickFiles())
                } label: {
                    Label(Loc.t("library.import"), systemImage: "plus")
                }
                .controlSize(.small)
            }

            table
            settingsRow
            progressRow

            HStack {
                Text(converter.statusMessage)
                    .font(Theme.monoSmall)
                    .foregroundStyle(Theme.dim)
                Spacer()
                Button(Loc.t("common.close")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 660, height: 500)
        .background(Theme.panel)
        .foregroundStyle(Theme.text)
    }

    private var table: some View {
        @Bindable var converter = model.converter
        return ScrollView {
            LazyVStack(spacing: 1) {
                ForEach(converter.items) { item in
                    HStack(spacing: 8) {
                        Text(item.displayName)
                            .font(Theme.monoSmall)
                            .lineLimit(1)
                        Spacer()
                        Text(stateLabel(item.state))
                            .font(.system(size: 9))
                            .foregroundStyle(stateColor(item.state))
                        ProgressView(value: item.progress)
                            .frame(width: 80)
                        Button {
                            converter.removeItem(item.id)
                        } label: {
                            Image(systemName: "minus.circle")
                                .font(.system(size: 10))
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                }
            }
        }
        .frame(height: 210)
        .background(Theme.panel2)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
    }

    private var settingsRow: some View {
        @Bindable var converter = model.converter
        return VStack(spacing: 8) {
            HStack(spacing: 12) {
                labeled(Loc.t("convert.format")) {
                    Picker("", selection: $converter.outputFormat) {
                        ForEach(Converter.OutputFormat.allCases, id: \.self) { format in
                            Text(format.label).tag(format)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 90)
                }
                labeled(Loc.t("convert.sampleRate")) {
                    Picker("", selection: $converter.sampleRate) {
                        Text("44.1 kHz").tag(44_100)
                        Text("48 kHz").tag(48_000)
                        Text("96 kHz").tag(96_000)
                    }
                    .labelsHidden()
                    .frame(width: 100)
                }
                labeled(Loc.t("convert.channels")) {
                    Picker("", selection: $converter.channels) {
                        Text("Mono").tag(1)
                        Text("Stereo").tag(2)
                    }
                    .labelsHidden()
                    .frame(width: 90)
                }
                if converter.outputFormat.usesBitrate {
                    labeled(Loc.t("convert.bitrate")) {
                        Picker("", selection: $converter.bitrateKbps) {
                            Text("128").tag(128)
                            Text("192").tag(192)
                            Text("256").tag(256)
                            Text("320").tag(320)
                        }
                        .labelsHidden()
                        .frame(width: 80)
                    }
                }
            }

            HStack(spacing: 8) {
                Button {
                    pickOutputDirectory()
                } label: {
                    Label(converter.outputDirectory?.path ?? Loc.t("convert.chooseOutput"), systemImage: "folder")
                        .font(Theme.monoSmall)
                }
                .controlSize(.small)

                Toggle(Loc.t("convert.preserveStructure"), isOn: $converter.preserveStructure)
                    .toggleStyle(.switch)
                    .controlSize(.mini)

                Spacer()
            }
        }
    }

    private var progressRow: some View {
        @Bindable var converter = model.converter
        return HStack(spacing: 8) {
            Button {
                converter.start()
            } label: {
                Label(Loc.t("convert.start"), systemImage: "play.fill")
            }
            .controlSize(.small)
            .disabled(converter.isRunning)

            if converter.isRunning {
                Button {
                    converter.isPaused ? converter.resume() : converter.pause()
                } label: {
                    Label(converter.isPaused ? Loc.t("convert.resume") : Loc.t("convert.pause"),
                          systemImage: converter.isPaused ? "play.fill" : "pause.fill")
                }
                .controlSize(.small)

                Button {
                    converter.cancel()
                } label: {
                    Label(Loc.t("convert.cancel"), systemImage: "xmark")
                }
                .controlSize(.small)
            }

            Spacer()
            Text("\(converter.items.filter { $0.state == .finished }.count)/\(converter.items.count)")
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.dim)
        }
    }

    private func pickFiles() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.audio]
        if panel.runModal() == .OK { return panel.urls }
        return []
    }

    private func pickOutputDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK {
            model.converter.outputDirectory = panel.url
        }
    }

    private func stateLabel(_ state: ConverterModel.FileItem.State) -> String {
        switch state {
        case .pending: return Loc.t("convert.pending")
        case .running: return Loc.t("convert.running")
        case .finished: return Loc.t("convert.finished")
        case .failed: return Loc.t("convert.failed")
        case .cancelled: return Loc.t("convert.cancelledState")
        }
    }

    private func stateColor(_ state: ConverterModel.FileItem.State) -> Color {
        switch state {
        case .pending: return Theme.dim
        case .running: return Theme.blue
        case .finished: return Theme.green
        case .failed: return Theme.red
        case .cancelled: return Theme.dim
        }
    }

    private func labeled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.dim)
            content()
        }
    }
}

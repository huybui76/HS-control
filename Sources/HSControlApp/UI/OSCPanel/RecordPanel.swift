import SwiftUI
import HSControlCore

/// Tab GHI: nguồn MIDI/OSC, thiết bị, template, filter, lane ghi.
struct RecordPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                sourceSection
                filterSection
                midiSection
                laneSection
                recordButton
            }
            .padding(10)
        }
    }

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle(Loc.t("rec.source"))
            Picker("", selection: Binding(
                get: { model.recSource },
                set: { model.recSource = $0; model.syncOSCDecodeGate() }
            )) {
                Text("OSC").tag(AppModel.RecSource.osc)
                Text("MIDI").tag(AppModel.RecSource.midi)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Picker("", selection: Binding(
                get: { model.recMode },
                set: { model.recMode = $0 }
            )) {
                Text(Loc.t("rec.chip.overdub")).tag(Recorder.Mode.overdub)
                Text(Loc.t("rec.chip.overwrite")).tag(Recorder.Mode.overwrite)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var filterSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle(Loc.t("rec.filter"))
            Picker("", selection: Binding(
                get: { model.recFilter },
                set: { model.recFilter = $0; model.markDirty() }
            )) {
                Text("/connect").tag(RecFilterPreset.connect)
                Text("+ Columns").tag(RecFilterPreset.connectColumns)
                Text(Loc.t("rec.filter.all")).tag(RecFilterPreset.all)
                Text("Regex").tag(RecFilterPreset.regex)
            }
            .labelsHidden()

            if model.recFilter == .regex {
                TextField("^/my/address", text: Binding(
                    get: { model.recFilterRegex },
                    set: { model.recFilterRegex = $0; model.markDirty() }
                ))
                .textFieldStyle(.plain)
                .font(Theme.monoSmall)
                .padding(5)
                .background(Theme.panel2)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }

            Text(OSCFilter.description(for: model.recFilter))
                .font(.system(size: 9))
                .foregroundStyle(Theme.dim)
        }
    }

    private var midiSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle(Loc.t("rec.midi"))
            if model.midiDevices.isEmpty {
                Text(Loc.t("midi.noDevices"))
                    .font(Theme.monoSmall)
                    .foregroundStyle(Theme.dim)
            } else {
                Picker("", selection: Binding(
                    get: { model.selectedMIDIDeviceID ?? "" },
                    set: { model.selectedMIDIDeviceID = $0 }
                )) {
                    ForEach(model.midiDevices) { device in
                        Text(device.name).tag(device.id)
                    }
                }
                .labelsHidden()
            }

            fieldRow(Loc.t("rec.template")) {
                TextField("", text: Binding(
                    get: { model.midiTemplate },
                    set: { model.midiTemplate = $0; model.markDirty() }
                ))
                .textFieldStyle(.plain)
                .font(Theme.monoSmall)
            }

            Picker(Loc.t("rec.noteMode"), selection: Binding(
                get: { model.midiNoteMode },
                set: { model.midiNoteMode = $0 }
            )) {
                Text(Loc.t("rec.noteMode.auto")).tag(Recorder.NoteMode.auto)
                Text("Trigger").tag(Recorder.NoteMode.trigger)
                Text("Piano").tag(Recorder.NoteMode.piano)
            }
            .labelsHidden()

            Toggle(Loc.t("midi.bounce"), isOn: Binding(
                get: { model.midiBounce },
                set: { model.midiBounce = $0 }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
        }
    }

    private var laneSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle(Loc.t("rec.lane"))
            if let folder = model.activeFolder {
                Picker("", selection: Binding(
                    get: { model.recLaneName },
                    set: { model.recLaneName = $0 }
                )) {
                    ForEach(folder.lanes.filter { $0.kind == .record || $0.kind == .video }) { lane in
                        Text(lane.name).tag(lane.name)
                    }
                }
                .labelsHidden()
            }
        }
    }

    private var recordButton: some View {
        Button {
            model.toggleRecording()
        } label: {
            HStack {
                Image(systemName: model.isRecording ? "stop.circle.fill" : "record.circle")
                Text(model.isRecording ? Loc.t("rec.stop") : Loc.t("rec.start"))
            }
            .font(.system(size: 12, weight: .semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .foregroundStyle(model.isRecording ? Theme.text : Theme.red)
            .background(model.isRecording ? Theme.red.opacity(0.25) : Theme.panel2)
            .clipShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
    }

    private func fieldRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.dim)
            content()
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(Theme.panel2)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(Theme.dim)
            .textCase(.uppercase)
    }
}

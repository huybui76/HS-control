import SwiftUI
import HSControlCore

/// Thanh transport + REC chips + timecode.
struct TransportBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                transportButtons
                    .frame(width: 178, alignment: .leading)

                timecodeDisplay

                Spacer(minLength: 8)

                infoStrip
                    .frame(maxWidth: 360, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().overlay(Theme.line)

            HStack(spacing: 8) {
                recChips
                Spacer(minLength: 4)
                speedPicker
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Theme.panel)
        }
        .background(Theme.panel2)
    }

    // MARK: - Nút

    private var transportButtons: some View {
        HStack(spacing: 6) {
            TransportButton(icon: "backward.end.fill", help: "Home") {
                model.seek(toFrame: 0)
            }
            TransportButton(
                icon: model.transport.isPlaying ? "pause.fill" : "play.fill",
                help: "Space",
                tint: Theme.green
            ) {
                model.togglePlay()
            }
            TransportButton(icon: "stop.fill", help: "S") {
                model.stop()
            }
            TransportButton(
                icon: "repeat",
                help: "L",
                tint: model.loop ? Theme.accent : Theme.dim
            ) {
                model.toggleLoop()
            }
            TransportButton(
                icon: "location.fill",
                help: "F",
                tint: model.followPlayhead ? Theme.accent : Theme.dim
            ) {
                model.followPlayhead.toggle()
            }
            TransportButton(
                icon: "scissors",
                help: "C",
                tint: model.timelineTool == .cut ? Theme.accent : Theme.dim
            ) {
                model.timelineTool = model.timelineTool == .cut ? .select : .cut
            }
        }
    }

    // MARK: - Timecode

    private var timecodeDisplay: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(model.transport.timecode)
                .font(Theme.timecodeFont)
                .foregroundStyle(model.isRecording ? Theme.red : Theme.text)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            HStack(spacing: 6) {
                Circle()
                    .fill(clockSourceColor)
                    .frame(width: 5, height: 5)
                Text(clockSourceLabel)
                    .font(Theme.monoSmall)
                    .foregroundStyle(Theme.dim)
            }
        }
    }

    private var clockSourceLabel: String {
        switch model.transport.clockSource {
        case "music": return Loc.t("clock.music")
        case "sfx": return Loc.t("clock.sfx")
        default: return Loc.t("clock.monotonic")
        }
    }

    private var clockSourceColor: Color {
        switch model.transport.clockSource {
        case "music": return Theme.green
        case "sfx": return Theme.blue
        default: return Theme.dim
        }
    }

    // MARK: - Info

    private var infoStrip: some View {
        HStack(spacing: 14) {
            infoBlock(
                title: Loc.t("info.next"),
                value: model.transport.nextCueTimecode ?? "--:--:--:--",
                detail: model.transport.nextCueName
            )
            infoBlock(
                title: Loc.t("info.remain"),
                value: formattedRemaining,
                detail: nil
            )
        }
    }

    private var formattedRemaining: String {
        guard let remaining = model.transport.remainingSeconds else { return "--:--:--:--" }
        return FrameMath.timecodeString(frame: remaining * model.transport.fps.value, fps: model.transport.fps)
    }

    private func infoBlock(title: String, value: String, detail: String?) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(title)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.dim)
            Text(value)
                .font(Theme.mono)
                .foregroundStyle(value.hasPrefix("--") ? Theme.dim : Theme.text)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(Theme.monoSmall)
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - REC chips

    private var recChips: some View {
        HStack(spacing: 5) {
            Chip(
                title: "REC",
                isOn: model.isRecording,
                tint: Theme.red
            ) {
                model.toggleRecording()
            }
            Chip(
                title: model.recMode == .overdub ? Loc.t("rec.chip.overdub") : Loc.t("rec.chip.overwrite"),
                isOn: true,
                tint: Theme.dim
            ) {
                model.recMode = model.recMode == .overdub ? .overwrite : .overdub
            }
            Chip(
                title: model.recSource == .osc ? "OSC" : "MIDI",
                isOn: true,
                tint: Theme.blue
            ) {
                model.recSource = model.recSource == .osc ? .midi : .osc
            }
            Chip(
                title: Loc.t("rec.chip.midi"),
                isOn: !model.midiDevices.isEmpty,
                tint: Theme.green
            ) {
                model.midiBounce.toggle()
            }
            Chip(
                title: Loc.t("rec.chip.bounce"),
                isOn: model.midiBounce,
                tint: Theme.yellow
            ) {
                model.midiBounce.toggle()
            }
            Chip(
                title: "SMPTE",
                isOn: model.project.settings.smpteInput,
                tint: Theme.blue
            ) {
                model.setSMPTEInput(!model.project.settings.smpteInput)
            }
            Chip(
                title: Loc.t("rec.chip.dedupe"),
                isOn: true,
                tint: Theme.dim
            ) {
                // Dedupe luôn bật trong Recorder; chip chỉ phản ánh trạng thái.
            }
        }
    }

    private var speedPicker: some View {
        HStack(spacing: 4) {
            Text(Loc.t("speed.label"))
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.dim)
            Picker("", selection: Binding(
                get: { model.speed },
                set: { model.setSpeed($0) }
            )) {
                ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { value in
                    Text(String(format: "%.2g×", value)).tag(value)
                }
            }
            .labelsHidden()
            .frame(width: 74)
        }
    }
}

// MARK: - Components

struct TransportButton: View {
    let icon: String
    let help: String
    var tint: Color = Theme.text
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 24)
                .foregroundStyle(tint)
                .background(Theme.panel)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct Chip: View {
    let title: String
    let isOn: Bool
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9.5, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .foregroundStyle(isOn ? tint : Theme.dim)
                .background(isOn ? tint.opacity(0.16) : Theme.panel)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(isOn ? tint.opacity(0.55) : Theme.line, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
    }
}

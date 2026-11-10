import SwiftUI
import HSControlCore

/// Thanh transport + REC chips + speed.
///
/// Timecode HIỆN TẠI/NEXT/CÒN LẠI đã chuyển lên `TimelineHeader` (hierarchy giống
/// HS TIMECODE), nên thanh này chỉ còn điều khiển — không còn hiển thị timecode lớn.
struct TransportBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        // Hai hàng như reference: hàng 1 = transport + speed, hàng 2 = REC chips.
        // Tách hàng để chip không bị cắt chữ khi cửa sổ hẹp.
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                transportButtons

                Spacer(minLength: 6)

                speedPicker

                Divider().frame(height: 18).overlay(Theme.line)

                clockSource
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            Divider().overlay(Theme.line.opacity(0.6))

            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    recChips
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Theme.panel2)
        }
        .background(Theme.panel)
    }

    // MARK: - Nút

    private var transportButtons: some View {
        HStack(spacing: 5) {
            TransportButton(icon: "backward.end.fill", help: Loc.t("transport.home")) {
                model.seek(toFrame: 0)
            }
            TransportButton(
                icon: "gobackward",
                help: Loc.t("transport.rewind")
            ) {
                model.nudge(frames: -model.transport.fps.value * 2)
            }
            TransportButton(
                icon: model.transport.isPlaying ? "pause.fill" : "play.fill",
                help: Loc.t("transport.playPause"),
                tint: Theme.green
            ) {
                model.togglePlay()
            }
            TransportButton(icon: "stop.fill", help: Loc.t("transport.stop")) {
                model.stop()
            }
            TransportButton(
                icon: "repeat",
                help: Loc.t("transport.loop"),
                tint: model.loop ? Theme.accent : Theme.dim
            ) {
                model.toggleLoop()
            }
            TransportButton(
                icon: "location.fill",
                help: Loc.t("transport.follow"),
                tint: model.followPlayhead ? Theme.accent : Theme.dim
            ) {
                model.followPlayhead.toggle()
            }
            TransportButton(
                icon: "scissors",
                help: Loc.t("transport.cut"),
                tint: model.timelineTool == .cut ? Theme.accent : Theme.dim
            ) {
                model.timelineTool = model.timelineTool == .cut ? .select : .cut
            }
        }
    }

    private var clockSource: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(clockSourceColor)
                .frame(width: 5, height: 5)
            Text(clockSourceLabel)
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.dim)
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
            .frame(width: 70)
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

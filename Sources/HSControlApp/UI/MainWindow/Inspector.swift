import SwiftUI
import HSControlCore

/// Inspector dưới timeline: thuộc tính cue hoặc clip audio đang chọn.
struct InspectorPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let clip = model.selectedClip {
                AudioInspector(clip: clip)
            } else if let cue = model.selectedCueDefinition,
                      let placement = model.selectedCuePlacements.first {
                CueInspector(definition: cue, placement: placement)
            } else {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.panel)
    }

    private var emptyState: some View {
        VStack(spacing: 4) {
            Image(systemName: "cursorarrow.click.2")
                .font(.system(size: 16))
                .foregroundStyle(Theme.dim)
            Text(Loc.t("inspector.empty"))
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.dim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Cue inspector

/// Inspector cue theo layout HS TIMECODE: TÊN / KÍCH HOẠT / ĐỘ DÀI / OSC / THAM SỐ,
/// hàng chọn mode (Trigger/Piano/Float), dải màu, và công tắc hiển thị.
///
/// Chỉ bind vào field model THỰC SỰ có: name, frame, durationFrames, address, args,
/// mode, color, isEnabled. Không thêm control giả (ví dụ "PHÁT NGAY" không có API riêng).
private struct CueInspector: View {
    @Environment(AppModel.self) private var model
    let definition: CueDefinition
    let placement: CuePlacement

    @State private var name: String = ""
    @State private var address: String = ""
    @State private var argsText: String = ""
    @State private var frameText: String = ""
    @State private var durationText: String = ""
    @State private var mode: CueMode = .trigger
    @State private var note: String = ""

    /// Bảng màu cố định — cùng tập cho mọi cue để operator nhận diện nhanh.
    private static let palette: [String] = [
        "#ff8a00", "#ffd24a", "#b6e04a", "#2ee06f", "#4fe0c8",
        "#4f8cff", "#8a6bff", "#c46bff", "#ff5fa8", "#ff3b3b",
        "#9a9aa5", "#5c5c66"
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(Loc.t("inspector.title"))
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.dim)
                    .textCase(.uppercase)
                    .tracking(0.8)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.top, 7)
            .padding(.bottom, 3)

            ScrollView {
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        fieldLabel(Loc.t("inspector.name")) {
                            TextField("", text: $name)
                                .textFieldStyle(.plain)
                                .onSubmit(apply)
                        }
                        fieldLabel(Loc.t("inspector.trigger")) {
                            TextField("", text: $frameText)
                                .textFieldStyle(.plain)
                                .onSubmit(apply)
                        }
                        fieldLabel(Loc.t("inspector.duration")) {
                            TextField("", text: $durationText)
                                .textFieldStyle(.plain)
                                .onSubmit(apply)
                        }
                        Toggle(Loc.t("inspector.enabled"), isOn: Binding(
                            get: { placement.isEnabled },
                            set: { model.updateCuePlacement(placement.id, enabled: $0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .fixedSize()
                    }

                    HStack(spacing: 10) {
                        fieldLabel(Loc.t("inspector.address")) {
                            TextField("", text: $address)
                                .textFieldStyle(.plain)
                                .font(Theme.mono)
                                .onSubmit(apply)
                        }
                        fieldLabel(Loc.t("inspector.args")) {
                            TextField("", text: $argsText)
                                .textFieldStyle(.plain)
                                .font(Theme.mono)
                                .onSubmit(apply)
                        }
                        fieldLabel(Loc.t("inspector.note")) {
                            TextField("", text: $note)
                                .textFieldStyle(.plain)
                                .onSubmit(apply)
                        }
                    }

                    HStack(spacing: 10) {
                        // Mode: 3 nút thay vì Picker để bấm nhanh khi vận hành.
                        HStack(spacing: 4) {
                            ForEach(CueMode.allCases, id: \.self) { value in
                                modeButton(value)
                            }
                        }

                        Divider().frame(height: 16).overlay(Theme.line)

                        // Màu cue: ghi vào `definition.color`.
                        HStack(spacing: 4) {
                            Text(Loc.t("inspector.color"))
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Theme.dim)
                            ForEach(Self.palette, id: \.self) { hex in
                                colorSwatch(hex)
                            }
                        }

                        Spacer(minLength: 0)

                        Button(Loc.t("inspector.apply")) { apply() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                .padding(10)
            }
        }
        .onAppear(perform: load)
        .onChange(of: placement.id) { _, _ in load() }
        .onChange(of: definition.id) { _, _ in load() }
    }

    private func modeButton(_ value: CueMode) -> some View {
        let isOn = mode == value
        return Button {
            mode = value
            apply()
        } label: {
            Text(value.label)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .foregroundStyle(isOn ? Theme.accent : Theme.dim)
                .background(isOn ? Theme.accent.opacity(0.14) : Theme.panel2)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(isOn ? Theme.accent.opacity(0.55) : Theme.line, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func colorSwatch(_ hex: String) -> some View {
        let isOn = (definition.color ?? "") == hex
        return Button {
            var updated = definition
            updated.color = hex
            model.updateCueDefinition(updated)
        } label: {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color(hex: hex))
                .frame(width: 13, height: 13)
                .overlay(
                    RoundedRectangle(cornerRadius: 2)
                        .strokeBorder(isOn ? Theme.text : Color.clear, lineWidth: 1.5)
                )
        }
        .buttonStyle(.plain)
    }

    private func load() {
        name = definition.name
        address = definition.address
        argsText = definition.args.displayText
        note = definition.note ?? ""
        mode = definition.mode
        frameText = FrameMath.timecodeString(frame: Double(placement.frame), fps: model.transport.fps)
        durationText = FrameMath.timecodeString(frame: Double(placement.durationFrames), fps: model.transport.fps)
    }

    private func apply() {
        var updated = definition
        updated.name = name
        updated.address = address
        updated.mode = mode
        updated.note = note.isEmpty ? nil : note
        updated.args = parseArgs(argsText)
        model.updateCueDefinition(updated)

        if let frame = FrameMath.parse(frameText, fps: model.transport.fps) {
            model.updateCuePlacement(placement.id, frame: Int(frame.rounded()))
        }
        if let duration = FrameMath.parse(durationText, fps: model.transport.fps) {
            model.updateCuePlacement(placement.id, duration: Int(duration.rounded()))
        }
    }

    /// Parse cặp kiểu đơn giản: số nguyên -> int, số thực -> float, còn lại -> string.
    private func parseArgs(_ text: String) -> [OSCArg] {
        let tokens = text.split(separator: " ").map(String.init).filter { !$0.isEmpty }
        return tokens.map { token in
            if let intValue = Int32(token) { return .int(intValue) }
            if let doubleValue = Float(token) { return .float(doubleValue) }
            if token == "true" || token == "false" { return .bool(token == "true") }
            return .string(token)
        }
    }
}

// MARK: - Audio inspector

private struct AudioInspector: View {
    @Environment(AppModel.self) private var model
    let clip: AudioClip

    @State private var type: AudioClipType = .music
    @State private var startText = ""
    @State private var sourceStartText = ""
    @State private var sourceEndText = ""
    @State private var volume: Double = 1
    @State private var fadeIn: Double = 0
    @State private var fadeOut: Double = 0
    @State private var muted = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(Loc.t("inspector.audioTitle"))
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.dim)
                    .textCase(.uppercase)
                    .tracking(0.8)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.top, 7)
            .padding(.bottom, 3)

            ScrollView {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Text(songName)
                        .font(Theme.mono)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)

                    Picker("", selection: $type) {
                        Text(AudioClipType.music.label).tag(AudioClipType.music)
                        Text(AudioClipType.sfx.label).tag(AudioClipType.sfx)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 140)
                    .onChange(of: type) { _, _ in apply() }

                    Spacer()

                    Toggle(Loc.t("audio.mute"), isOn: $muted)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .onChange(of: muted) { _, _ in apply() }
                }

                HStack(spacing: 10) {
                    fieldLabel(Loc.t("audio.start")) {
                        TextField("", text: $startText)
                            .textFieldStyle(.plain)
                            .onSubmit(apply)
                    }
                    fieldLabel(Loc.t("audio.sourceStart")) {
                        TextField("", text: $sourceStartText)
                            .textFieldStyle(.plain)
                            .onSubmit(apply)
                    }
                    fieldLabel(Loc.t("audio.sourceEnd")) {
                        TextField("", text: $sourceEndText)
                            .textFieldStyle(.plain)
                            .onSubmit(apply)
                    }
                }

                HStack(spacing: 14) {
                    slider(Loc.t("audio.volume"), value: $volume, range: 0...1)
                    slider(Loc.t("audio.fadeIn"), value: $fadeIn, range: 0...5)
                    slider(Loc.t("audio.fadeOut"), value: $fadeOut, range: 0...5)
                    Button(Loc.t("inspector.apply")) { apply() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button(Loc.t("audio.cutAtPlayhead")) {
                        model.cutClip(clip.id, atFrame: Int(model.transport.frame.rounded()))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(10)
            }
        }
        .onAppear(perform: load)
        .onChange(of: clip.id) { _, _ in load() }
    }

    private var songName: String {
        model.project.song(withID: clip.songID)?.name ?? Loc.t("audio.missing")
    }

    private func load() {
        type = clip.type
        startText = FrameMath.timecodeString(frame: clip.timelineStart * model.transport.fps.value, fps: model.transport.fps)
        sourceStartText = String(format: "%.3f", clip.sourceStart)
        sourceEndText = String(format: "%.3f", clip.sourceEnd)
        volume = clip.volume
        fadeIn = clip.fadeIn
        fadeOut = clip.fadeOut
        muted = clip.isMuted
    }

    private func apply() {
        var updated = clip
        updated.type = type
        updated.volume = volume
        updated.fadeIn = fadeIn
        updated.fadeOut = fadeOut
        updated.isMuted = muted
        if let frame = FrameMath.parse(startText, fps: model.transport.fps) {
            updated.timelineStart = max(0, frame / model.transport.fps.value)
        }
        if let value = Double(sourceStartText) { updated.trimStart(toSource: value) }
        if let value = Double(sourceEndText) { updated.trimEnd(toSource: value) }
        model.updateAudioClip(updated)
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.dim)
            Slider(value: value, in: range)
                .frame(width: 110)
                .onChange(of: value.wrappedValue) { _, _ in apply() }
        }
    }
}

private func fieldLabel<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 2) {
        Text(title)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Theme.dim)
        content()
            .font(Theme.mono)
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(Theme.panel2)
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

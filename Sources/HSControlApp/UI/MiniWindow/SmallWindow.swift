import SwiftUI
import AppKit
import HSControlCore

/// SMALL window 454×468. Chỉ hiển thị state — KHÔNG bao giờ tự thành time source.
struct SmallWindow: View {
    @Environment(AppModel.self) private var model
    @State private var pinOnTop = false
    @State private var window: NSWindow?

    var body: some View {
        VStack(spacing: 0) {
            header

            VStack(spacing: 10) {
                timecodeBlock
                progressBlock
                transportButtons
                songPicker
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        // Kích thước chuẩn của SMALL: 454×468 (min 340×360).
        .frame(minWidth: 340, maxWidth: .infinity, minHeight: 360, maxHeight: .infinity)
        // Cửa sổ SMALL do AppKit tạo nên không được SwiftUI dựng lại khi đổi ngôn ngữ;
        // đọc `model.language` + `.id` buộc toàn bộ cây view dựng lại với chuỗi mới.
        .id(model.language)
        .background(Theme.bg)
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        // Kích thước/level do `SmallWindowController` quản lý; ở đây chỉ áp dụng ghim.
        .background(WindowAccessor { resolved in
            if window !== resolved { window = resolved }
            applyPin()
        })
        .onChange(of: pinOnTop) { _, _ in applyPin() }

    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 7, height: 7)
            Text(statusText)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(statusColor)

            Spacer()

            Text(model.transport.activeSongName)
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.dim)
                .lineLimit(1)

            Button {
                pinOnTop.toggle()
            } label: {
                Image(systemName: pinOnTop ? "pin.fill" : "pin")
                    .font(.system(size: 11))
                    .foregroundStyle(pinOnTop ? Theme.accent : Theme.dim)
            }
            .buttonStyle(.borderless)
            .help(Loc.t("small.pin"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Theme.panel)
    }

    /// SMALL hiển thị state của Main. Không tự đổi clock source hay Bài.
    private var statusColor: Color {
        if model.isRecording { return Theme.red }
        return model.transport.isPlaying ? Theme.green : Theme.dim
    }

    private var statusText: String {
        if model.isRecording { return "REC" }
        return model.transport.isPlaying ? Loc.t("small.playing") : Loc.t("small.stopped")
    }

    // MARK: - Timecode

    private var timecodeBlock: some View {
        VStack(spacing: 2) {
            Text(model.transport.timecode)
                .font(.system(size: 40, weight: .semibold, design: .monospaced))
                .foregroundStyle(model.isRecording ? Theme.red : Theme.text)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize(horizontal: false, vertical: true)
                .minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
    }

    // MARK: - Next / Remain / Progress

    private var progressBlock: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                smallInfo(
                    Loc.t("small.next"),
                    model.transport.nextCueTimecode ?? "--:--:--:--"
                )
                smallInfo(
                    Loc.t("small.remain"),
                    remainText
                )
            }

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Theme.panel2)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Theme.accent)
                        .frame(width: max(0, geometry.size.width * model.transport.contentEndFraction))
                }
            }
            .frame(height: 4)
        }
    }

    private var remainText: String {
        guard let remaining = model.transport.remainingSeconds else { return "--:--:--:--" }
        return FrameMath.timecodeString(frame: remaining * model.transport.fps.value, fps: model.transport.fps)
    }

    private func smallInfo(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.dim)
            Text(value)
                .font(Theme.mono)
                .foregroundStyle(value.hasPrefix("--") ? Theme.dim : Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Transport

    private var transportButtons: some View {
        HStack(spacing: 10) {
            smallButton(icon: "backward.end.fill") { model.seek(toFrame: 0) }
            smallButton(
                icon: model.transport.isPlaying ? "pause.fill" : "play.fill",
                tint: Theme.green
            ) { model.togglePlay() }
            smallButton(icon: "stop.fill") { model.stop() }
            smallButton(
                icon: "repeat",
                tint: model.loop ? Theme.accent : Theme.dim
            ) { model.toggleLoop() }
        }
    }

    private func smallButton(icon: String, tint: Color = Theme.text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .foregroundStyle(tint)
                .background(Theme.panel)
                .clipShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bài

    private var songPicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Loc.t("left.songs"))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.dim)

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.project.songs) { folder in
                        Button {
                            // Hai chiều: SMALL chọn Bài -> Main cũng chuyển.
                            model.selectFolder(folder.id)
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(Color(hex: folder.color))
                                    .frame(width: 5, height: 5)
                                Text(folder.name)
                                    .font(Theme.monoSmall)
                                    .foregroundStyle(folder.id == model.activeFolderID ? Theme.text : Theme.dim)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(folder.id == model.activeFolderID ? Theme.panel2 : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    // MARK: - Always on top

    private func applyPin() {
        window?.level = pinOnTop ? .floating : .normal
    }
}

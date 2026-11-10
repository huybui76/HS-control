import SwiftUI
import HSControlCore

/// Header hiển thị HIỆN TẠI / NEXT / CÒN LẠI phía trên timeline.
///
/// Nguồn dữ liệu là `TransportSnapshot` — KHÔNG tính toán thời gian riêng ở UI:
/// - HIỆN TẠI = timecode của playhead
/// - NEXT = cue kế tiếp (engine đã tính, kèm tên cue)
/// - CÒN LẠI = thời gian còn lại tới cuối nội dung
///
/// Không có state mới, không đụng playback engine.
struct TimelineHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            block(
                title: Loc.t("info.current"),
                value: model.transport.timecode,
                detail: nil,
                tint: model.isRecording ? Theme.red : Theme.text,
                alignment: .leading
            )
            .frame(maxWidth: .infinity, alignment: .leading)

            divider

            block(
                title: Loc.t("info.next"),
                value: model.transport.nextCueTimecode ?? "--:--:--:--",
                detail: model.transport.nextCueName,
                tint: Theme.green,
                alignment: .center
            )
            .frame(maxWidth: .infinity, alignment: .center)

            divider

            block(
                title: Loc.t("info.remain"),
                value: remainingText,
                detail: nil,
                tint: Theme.blue,
                alignment: .trailing
            )
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(Theme.panel2)
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.line)
            .frame(width: 1, height: 34)
            .padding(.horizontal, 8)
    }

    private var remainingText: String {
        guard let remaining = model.transport.remainingSeconds else { return "--:--:--:--" }
        return FrameMath.timecodeString(
            frame: remaining * model.transport.fps.value,
            fps: model.transport.fps
        )
    }

    private func block(
        title: String,
        value: String,
        detail: String?,
        tint: Color,
        alignment: HorizontalAlignment
    ) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(title)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.dim)
                .textCase(.uppercase)
                .tracking(0.8)

            Text(value)
                .font(Theme.timecodeSmall)
                .foregroundStyle(value.hasPrefix("--") ? Theme.dim : tint)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(Theme.monoSmall)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
            }
        }
    }
}

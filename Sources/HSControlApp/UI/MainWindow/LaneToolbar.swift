import SwiftUI
import HSControlCore

/// Thanh thêm lane — nằm TRÊN timeline, ngoài vùng timeline.
///
/// Tách khỏi timeline để thao tác cấu trúc (thêm lane) không bị lẫn với thao tác
/// nội dung (kéo cue, trim clip). Ba nút tương ứng ba loại lane V / A / R.
struct LaneToolbar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 7) {
            Text(Loc.t("lane.toolbar"))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.dim)
                .textCase(.uppercase)
                .tracking(0.7)

            addButton(kind: .video, tint: Theme.blue, help: Loc.t("lane.addVideo"))
            addButton(kind: .audio, tint: Theme.green, help: Loc.t("lane.addAudio"))
            addButton(kind: .record, tint: Theme.accent, help: Loc.t("lane.addRecord"))

            Spacer(minLength: 0)

            if !model.statusMessage.isEmpty {
                Text(model.statusMessage)
                    .font(Theme.monoSmall)
                    .foregroundStyle(Theme.yellow)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Theme.panel)
        .confirmationDialog(
            Loc.t("lane.removeTitle", "\(pendingLaneName)"),
            isPresented: Binding(
                get: { model.pendingLaneDeletionID != nil },
                set: { if !$0 { model.pendingLaneDeletionID = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(Loc.t("lane.removeConfirm"), role: .destructive) {
                if let id = model.pendingLaneDeletionID {
                    model.removeLane(id: id)
                }
                model.pendingLaneDeletionID = nil
            }
            Button(Loc.t("lane.cancel"), role: .cancel) {
                model.pendingLaneDeletionID = nil
            }
        } message: {
            Text(deleteMessage)
        }
    }

    private var pendingLaneName: String {
        model.activeFolder?.lane(withID: model.pendingLaneDeletionID ?? UUID())?.name ?? ""
    }

    private var deleteMessage: String {
        guard let id = model.pendingLaneDeletionID,
              let summary = model.laneDeletionSummary(id: id) else {
            return Loc.t("lane.removeSafeNote")
        }
        let detail = Loc.t("lane.removeDetail", summary.cueCount, summary.clipCount)
        return "\(detail)\n\n\(Loc.t("lane.removeSafeNote"))"
    }

    private func addButton(kind: LaneKind, tint: Color, help: String) -> some View {
        Button {
            model.addLane(kind: kind)
        } label: {
            HStack(spacing: 3) {
                Text("+")
                    .font(.system(size: 11, weight: .bold))
                Text(kind.shortLabel)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(tint.opacity(0.12))
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(tint.opacity(0.45), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

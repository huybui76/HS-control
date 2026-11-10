import SwiftUI
import HSControlCore

/// Toolbar ngay trên timeline: nhóm thao tác timeline + thêm lane V/A/R.
///
/// Giữ nguyên các hành vi đã có (thêm lane, chọn công cụ, follow). Chỉ tổ chức lại
/// thành nhóm rõ ràng để vận hành show: công cụ chọn/cắt/trim, rồi thêm lane.
struct LaneToolbar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            // Nhóm công cụ timeline.
            HStack(spacing: 4) {
                toolButton(.select, icon: "cursorarrow", title: Loc.t("toolbar.select"))
                toolButton(.cut, icon: "scissors", title: Loc.t("toolbar.cut"))
                toolButton(.quickCut, icon: "scissors.badge.ellipsis", title: Loc.t("toolbar.quickCut"))

                toggleButton(
                    icon: "location.fill",
                    title: Loc.t("toolbar.follow"),
                    isOn: model.followPlayhead
                ) {
                    model.followPlayhead.toggle()
                }
            }

            divider

            // Nhóm thêm lane.
            HStack(spacing: 4) {
                Text(Loc.t("lane.toolbar"))
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.dim)
                    .textCase(.uppercase)
                    .tracking(0.7)

                addButton(kind: .video, tint: Theme.blue, help: Loc.t("lane.addVideo"))
                addButton(kind: .audio, tint: Theme.green, help: Loc.t("lane.addAudio"))
                addButton(kind: .record, tint: Theme.accent, help: Loc.t("lane.addRecord"))
            }

            Spacer(minLength: 0)

            if !model.statusMessage.isEmpty {
                Text(model.statusMessage)
                    .font(Theme.monoSmall)
                    .foregroundStyle(Theme.yellow)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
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

    private var divider: some View {
        Rectangle().fill(Theme.line).frame(width: 1, height: 16)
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

    private func toolButton(_ tool: AppModel.TimelineTool, icon: String, title: String) -> some View {
        let isOn = model.timelineTool == tool
        return Button {
            model.timelineTool = tool
        } label: {
            HStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 9))
                Text(title).font(Theme.monoSmall)
            }
            .foregroundStyle(isOn ? Theme.accent : Theme.dim)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(isOn ? Theme.accent.opacity(0.14) : Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(isOn ? Theme.accent.opacity(0.5) : Theme.line, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func toggleButton(
        icon: String,
        title: String,
        isOn: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 9))
                Text(title).font(Theme.monoSmall)
            }
            .foregroundStyle(isOn ? Theme.accent : Theme.dim)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(isOn ? Theme.accent.opacity(0.14) : Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(isOn ? Theme.accent.opacity(0.5) : Theme.line, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

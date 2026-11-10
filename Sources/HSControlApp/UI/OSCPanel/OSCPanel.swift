import SwiftUI
import HSControlCore

/// Panel phải: OSC / LAN / GHI / MON.
///
/// Thứ tự tab theo reference HS TIMECODE. LAN hiện là placeholder: chưa có tính năng
/// mạng LAN trong core nên KHÔNG giả lập hành vi, chỉ nêu rõ trạng thái.
struct RightPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        VStack(spacing: 0) {
            Picker("", selection: $model.selectedTab) {
                ForEach(AppModel.RightTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)

            Divider().overlay(Theme.line)

            switch model.selectedTab {
            case .osc: OSCPanel()
            case .lan: LANPlaceholderPanel()
            case .record: RecordPanel()
            case .monitor: MonitorPanel()
            }
        }
        .background(Theme.panel)
    }
}

/// Tab LAN — chưa có tính năng trong core. Không giả lập, không tuyên bố đã hoàn thành.
private struct LANPlaceholderPanel: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Loc.t("panel.lan.notAvailable"))
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.dim)
            Text(Loc.t("panel.lan.hint"))
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.dim.opacity(0.7))
            Spacer()
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

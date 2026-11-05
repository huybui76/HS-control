import SwiftUI
import HSControlCore

/// Panel phải: OSC / GHI / MON.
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
            case .record: RecordPanel()
            case .monitor: MonitorPanel()
            }
        }
        .background(Theme.panel)
    }
}

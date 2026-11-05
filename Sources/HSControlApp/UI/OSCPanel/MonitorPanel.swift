import SwiftUI
import HSControlCore

/// Tab MON: OSC + MIDI monitor. Chỉ hoạt động khi user bật.
struct MonitorPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().overlay(Theme.line)
            content
        }
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            Toggle(isOn: Binding(
                get: { model.monitorEnabled },
                set: { model.setMonitorEnabled($0) }
            )) {
                Text(Loc.t("mon.enable"))
                    .font(Theme.monoSmall)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            Button {
                model.setMonitorPaused(!model.monitorPaused)
            } label: {
                Image(systemName: model.monitorPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 10))
            }
            .buttonStyle(.borderless)
            .help(Loc.t("mon.pause"))

            Button {
                model.clearMonitor()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 10))
            }
            .buttonStyle(.borderless)
            .help(Loc.t("mon.clear"))

            Spacer()

            TextField(Loc.t("mon.filter"), text: Binding(
                get: { model.monitorFilter },
                set: {
                    model.monitorFilter = $0
                    model.monitor.setFilter($0)
                }
            ))
            .textFieldStyle(.plain)
            .font(Theme.monoSmall)
            .frame(width: 100)
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(Theme.panel2)
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .padding(8)
    }

    private var content: some View {
        Group {
            if !model.monitorEnabled {
                disabledState
            } else if rows.isEmpty {
                emptyState
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(rows) { row in
                                MonitorRowView(row: row)
                                    .id(row.id)
                            }
                        }
                        .padding(6)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var rows: [OSCMonitor.Row] {
        let filter = model.monitorFilter.lowercased()
        guard !filter.isEmpty else { return model.monitorRows }
        return model.monitorRows.filter {
            $0.address.lowercased().contains(filter) || $0.argsText.lowercased().contains(filter)
        }
    }

    private var disabledState: some View {
        VStack(spacing: 6) {
            Image(systemName: "eye.slash")
                .font(.system(size: 16))
                .foregroundStyle(Theme.dim)
            Text(Loc.t("mon.disabled"))
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.dim)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        Text(Loc.t("mon.empty"))
            .font(Theme.monoSmall)
            .foregroundStyle(Theme.dim)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct MonitorRowView: View {
    @Environment(AppModel.self) private var model
    let row: OSCMonitor.Row

    var body: some View {
        HStack(spacing: 6) {
            Rectangle()
                .fill(row.isOutgoing ? Theme.blue : Theme.green)
                .frame(width: 2)

            Text(row.address)
                .font(Theme.monoSmall)
                .foregroundStyle(row.isOutgoing ? Theme.blue : Theme.text)
                .lineLimit(1)

            Text(row.argsText)
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.dim)
                .lineLimit(1)

            Spacer(minLength: 4)

            if !row.isOutgoing, OSCLearn.isLearnable(row.address) {
                Button {
                    model.addCue(fromMonitor: row)
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 10))
                }
                .buttonStyle(.borderless)
                .help(Loc.t("mon.addCue"))
            }
        }
        .padding(.vertical, 1)
    }
}

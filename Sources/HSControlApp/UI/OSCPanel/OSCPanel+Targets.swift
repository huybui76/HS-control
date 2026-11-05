import SwiftUI
import HSControlCore

/// Tab OSC: cổng nghe, danh sách target, verify hai chiều, gửi thử.
struct OSCPanel: View {
    @Environment(AppModel.self) private var model

    @State private var testAddress = "/composition/layers/1/clips/1/connect"
    @State private var testArg = "1"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                listenSection
                testSection
                targetsSection
                statsSection
            }
            .padding(10)
        }
    }

    // MARK: - Nghe

    private var listenSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle(Loc.t("osc.listen"))

            HStack(spacing: 6) {
                TextField("", value: Binding(
                    get: { Int(model.listenPort) },
                    set: { model.listenPort = UInt16(max(1, min(65535, $0))) }
                ), format: .number)
                .textFieldStyle(.plain)
                .font(Theme.mono)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(Theme.panel2)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .frame(width: 90)

                Button(Loc.t("osc.apply")) {
                    model.setOSCReceiverActive(true)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Toggle(Loc.t("osc.testReceiver"), isOn: Binding(
                    get: { model.oscReceiverActive },
                    set: { model.setOSCReceiverActive($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)

                Spacer()

                Circle()
                    .fill(model.oscReceiveStats.isListening ? Theme.green : Theme.red)
                    .frame(width: 6, height: 6)
                Text(model.oscReceiveStats.isListening ? Loc.t("osc.listening") : Loc.t("osc.stopped"))
                    .font(Theme.monoSmall)
                    .foregroundStyle(Theme.dim)
            }
        }
    }

    // MARK: - Gửi thử

    private var testSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle(Loc.t("osc.test"))

            HStack(spacing: 6) {
                TextField("", text: $testAddress)
                    .textFieldStyle(.plain)
                    .font(Theme.mono)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(Theme.panel2)
                    .clipShape(RoundedRectangle(cornerRadius: 4))

                TextField("", text: $testArg)
                    .textFieldStyle(.plain)
                    .font(Theme.mono)
                    .frame(width: 44)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(Theme.panel2)
                    .clipShape(RoundedRectangle(cornerRadius: 4))

                Button(Loc.t("osc.send")) {
                    model.sendTestMessage(address: testAddress, args: parsedArgs)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private var parsedArgs: [OSCArg] {
        guard !testArg.isEmpty else { return [] }
        if let intValue = Int32(testArg) { return [.int(intValue)] }
        if let floatValue = Float(testArg) { return [.float(floatValue)] }
        return [.string(testArg)]
    }

    // MARK: - Targets

    private var targetsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                sectionTitle(Loc.t("osc.targets"))
                Spacer()
                Button {
                    model.addTarget()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
            }

            ForEach(model.targets) { target in
                TargetRow(target: target)
            }
        }
    }

    // MARK: - Stats

    private var statsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            sectionTitle(Loc.t("osc.stats"))
            let stats = model.oscReceiveStats
            statRow(Loc.t("osc.packets"), "\(stats.packets)")
            statRow(Loc.t("osc.decoded"), "\(stats.decoded)")
            statRow(Loc.t("osc.dropped"), "\(stats.dropped)")
            statRow(Loc.t("osc.connections"), "\(stats.connections)")
            Text(Loc.t("osc.gateHint"))
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.dim)
                .padding(.top, 2)
        }
    }

    private func statRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(Theme.monoSmall).foregroundStyle(Theme.dim)
            Spacer()
            Text(value).font(Theme.monoSmall).foregroundStyle(Theme.text).monospacedDigit()
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(Theme.dim)
            .textCase(.uppercase)
    }
}

// MARK: - Target row

private struct TargetRow: View {
    @Environment(AppModel.self) private var model
    let target: OSCTarget

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                Circle()
                    .fill(target.verified ? Theme.green : (target.isEnabled ? Theme.dim : Theme.red.opacity(0.6)))
                    .frame(width: 6, height: 6)

                TextField("", text: Binding(
                    get: { target.name },
                    set: { var copy = target; copy.name = $0; model.updateTarget(copy) }
                ))
                .textFieldStyle(.plain)
                .font(Theme.monoSmall)

                Toggle("", isOn: Binding(
                    get: { target.isEnabled },
                    set: { var copy = target; copy.isEnabled = $0; model.updateTarget(copy) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()

                Button {
                    model.verifyTarget(target.id)
                } label: {
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 10))
                }
                .buttonStyle(.borderless)
                .help(Loc.t("osc.verifyHelp"))

                Button {
                    model.removeTarget(target.id)
                } label: {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 10))
                }
                .buttonStyle(.borderless)
            }

            HStack(spacing: 6) {
                TextField("", text: Binding(
                    get: { target.host },
                    set: { var copy = target; copy.host = $0; model.updateTarget(copy) }
                ))
                .textFieldStyle(.plain)
                .font(Theme.monoSmall)

                TextField("", value: Binding(
                    get: { Int(target.port) },
                    set: { var copy = target; copy.port = UInt16(max(1, min(65535, $0))); model.updateTarget(copy) }
                ), format: .number)
                .textFieldStyle(.plain)
                .font(Theme.monoSmall)
                .frame(width: 54)

                Text(target.verified ? Loc.t("osc.verified") : Loc.t("osc.unverified"))
                    .font(.system(size: 9))
                    .foregroundStyle(target.verified ? Theme.green : Theme.dim)
            }
            .padding(.leading, 12)
        }
        .padding(6)
        .background(Theme.panel2)
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

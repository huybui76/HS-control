import Foundation
import HSControlCore

extension AppModel {

    // MARK: - OSC receive

    func startOSC() {
        // Không tự listen khi mới mở app.
        syncOSCDecodeGate()
        oscReceiver.setHandlers(
            message: { [weak self] message, source in
                Task { @MainActor in self?.handleIncomingOSC(message, source: source) }
            },
            raw: nil
        )
        monitor.setEnabled(monitorEnabled)
        learn.setEnabled(osLearnEnabled)
    }

    func stopOSC() {
        oscReceiver.stop()
        oscSender.shutdown()
    }

    /// Có cần decode không: REC (khi nguồn OSC) HOẶC monitor HOẶC learn.
    /// Test OSC bật nhưng không cần decode vẫn phải decode để hiển thị.
    func needsDecode() -> Bool {
        if monitorEnabled || osLearnEnabled { return true }
        if isRecording, recSource == .osc { return true }
        return false
    }

    /// Mở socket nhận OSC. Chỉ gọi khi user bật Test OSC hoặc khi bắt đầu REC.
    func applyListenPort() {
        guard listenPort > 0 else { return }
        do {
            try oscReceiver.start(port: listenPort)
            statusMessage = ""
        } catch {
            statusMessage = "\(Loc.t("status.portFailed")) \(listenPort): \(error.localizedDescription)"
        }
    }

    /// Bật/tắt "Test OSC" (nhận OSC). Tắt = đóng socket, không tốn CPU.
    func setOSCReceiverActive(_ active: Bool) {
        oscReceiverActive = active
        if active {
            applyListenPort()
        } else if !isRecording {
            oscReceiver.stop()
        }
        syncOSCDecodeGate()
    }

    /// REC cần socket; bật tự động khi ghi và tắt lại nếu user không cần nghe.
    func ensureReceiverForRecording() {
        if !oscReceiverActive {
            applyListenPort()
        }
        syncOSCDecodeGate()
    }

    /// ĐÂY là công tắc hiệu năng: REC OFF + MON OFF + LEARN OFF -> không decode.
    func syncOSCDecodeGate() {
        oscReceiver.setDecodeEnabled(needsDecode())
    }

    func setMonitorEnabled(_ value: Bool) {
        monitorEnabled = value
        monitor.setEnabled(value)
        if !value { monitorRows = [] }
        syncOSCDecodeGate()
        pullMonitorIfVisible()
    }

    func setMonitorPaused(_ value: Bool) {
        monitorPaused = value
        monitor.setPaused(value)
    }

    func clearMonitor() {
        monitor.clear()
        monitorRows = []
    }

    func setLearnEnabled(_ value: Bool) {
        osLearnEnabled = value
        learn.setEnabled(value)
        syncOSCDecodeGate()
    }

    func handleIncomingOSC(_ message: OSCMessage, source: String) {
        // Verify là transaction riêng: chạy trước cả filter để reply luôn được xử lý,
        // nhưng KHÔNG được làm thay đổi handler của receiver (nếu không monitor sẽ mất).
        if message.address == OSCVerify.replyAddress {
            let verifier = self.verifier
            Task { await verifier.handleIncoming(message) }
        }
        // Telemetry bị chặn trước khi vào bất kỳ pipeline nào.
        guard !OSCFilter.isBlockedAddress(message.address) else { return }
        let now = DispatchTime.now().uptimeNanoseconds

        if monitorEnabled, !monitorPaused {
            monitor.recordIncoming(message, source: source, timestampNanos: now)
        }
        learn.observe(address: message.address, args: message.args, timestampNanos: now)

        if isRecording, recSource == .osc {
            recordOSCMessage(message)
        }
    }

    // MARK: - OSC send

    /// Gửi một message tới toàn bộ target đang bật. Một target lỗi không ảnh hưởng target khác.
    func dispatchOSC(_ message: OSCMessage) {
        let enabled = targets.filter(\.isEnabled)
        guard !enabled.isEmpty else { return }
        for target in enabled {
            _ = oscSender.send(message, to: target)
        }
        if monitorEnabled {
            monitor.recordOutgoing(
                message,
                targetName: Loc.t("monitor.outgoing"),
                timestampNanos: DispatchTime.now().uptimeNanoseconds
            )
        }
    }

    func sendTestMessage(address: String, args: [OSCArg]) {
        let message = OSCMessage(address: address, args: args)
        let results = oscSender.broadcast(message, targets: targets)
        let sent = results.filter(\.sent).count
        statusMessage = "\(Loc.t("osc.sent")) \(sent)/\(results.count)"
    }

    /// Verify HAI CHIỀU: gửi challenge token, chỉ verified khi nhận lại đúng token.
    ///
    /// Không bao giờ coi "đã gửi UDP" — hoặc một telemetry ngẫu nhiên — là verified.
    func verifyTarget(_ targetID: UUID) {
        guard let index = targets.firstIndex(where: { $0.id == targetID }) else { return }
        targets[index].verified = false
        let target = targets[index]
        statusMessage = "\(target.name): \(Loc.t("osc.verifying"))"

        Task { @MainActor in
            let sender = oscSender
            let verifier = self.verifier
            let result = await verifier.verify(target: target) { message, destination in
                _ = sender.send(message, to: destination)
            }
            if let current = self.targets.firstIndex(where: { $0.id == targetID }) {
                self.targets[current].verified = result.verified
            }
            if result.verified, let ms = result.roundTripMilliseconds {
                self.statusMessage = "\(target.name): \(Loc.t("osc.verified")) · \(Int(ms)) ms"
            } else {
                self.statusMessage = "\(target.name): \(Loc.t("osc.verifyFailed")) (\(result.reason))"
            }
        }
    }

    func addTarget() {
        targets.append(OSCTarget(name: "Target \(targets.count + 1)", host: "127.0.0.1", port: 7001))
        markDirty()
    }

    func removeTarget(_ id: UUID) {
        targets.removeAll { $0.id == id }
        markDirty()
    }

    func updateTarget(_ target: OSCTarget) {
        guard let index = targets.firstIndex(where: { $0.id == target.id }) else { return }
        targets[index] = target
        oscSender.invalidateResolution(for: target.id)
        markDirty()
    }
}

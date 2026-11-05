import Foundation
import HSControlCore

/// Cầu nối thread-safe giữa UI (@MainActor) và engine (background queue).
///
/// Engine cần tra URL file và gửi OSC từ queue riêng, nên không thể gọi thẳng @MainActor model.
/// Hub này giữ snapshot đã bảo vệ bằng lock; UI chỉ *ghi* snapshot khi cấu hình đổi.
final class RealtimeHub: @unchecked Sendable {

    private struct State {
        var songURLs: [UUID: URL] = [:]
        var targets: [OSCTarget] = []
        var monitorEnabled = false
        var monitorPaused = false
        /// Message app vừa gửi đi — chặn tự ghi echo khi REC.
        var outgoing: [OutgoingKey] = []
        var outgoingSet: Set<OutgoingKey> = []
        var suppressionEnabled = false
    }

    struct OutgoingKey: Hashable {
        var address: String
        var args: String
        var frame: Int
    }

    private let lock = NSLock()
    private var state = State()
    let sender = OSCSender()
    let monitor = OSCMonitor()

    // MARK: - Cấu hình (gọi từ MainActor)

    func setSongURL(_ url: URL?, for songID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        state.songURLs[songID] = url
    }

    func removeSongURL(for songID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        state.songURLs.removeValue(forKey: songID)
    }

    func setTargets(_ targets: [OSCTarget]) {
        lock.lock()
        defer { lock.unlock() }
        state.targets = targets
    }

    func setMonitor(enabled: Bool, paused: Bool) {
        lock.lock()
        defer { lock.unlock() }
        state.monitorEnabled = enabled
        state.monitorPaused = paused
    }

    // MARK: - Đọc (gọi từ engine queue)

    func songURL(_ songID: UUID) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        return state.songURLs[songID]
    }

    func enabledTargets() -> [OSCTarget] {
        lock.lock()
        defer { lock.unlock() }
        return state.targets.filter(\.isEnabled)
    }

    func isMonitorActive() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return state.monitorEnabled && !state.monitorPaused
    }

    /// Bật/tắt chặn echo (chỉ khi REC).
    func setEchoSuppression(enabled: Bool) {
        lock.lock()
        defer { lock.unlock() }
        state.suppressionEnabled = enabled
        if !enabled {
            state.outgoing.removeAll(keepingCapacity: true)
            state.outgoingSet.removeAll(keepingCapacity: true)
        }
    }

    /// Gọi khi engine bắn cue trong lúc REC — ghi lại để nhận diện echo và bỏ qua.
    func noteOutgoing(_ message: OSCMessage, frame: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard state.suppressionEnabled else { return }
        let key = OutgoingKey(address: message.address, args: message.args.displayText, frame: frame)
        state.outgoingSet.insert(key)
        state.outgoing.append(key)
        while state.outgoing.count > 1024 {
            let oldest = state.outgoing.removeFirst()
            state.outgoingSet.remove(oldest)
        }
    }

    /// Cửa sổ ±2 frame quanh vị trí nhận để bù jitter mạng.
    func isSelfEcho(_ message: OSCMessage, frame: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard state.suppressionEnabled else { return false }
        let args = message.args.displayText
        for delta in -2...2 {
            if state.outgoingSet.contains(OutgoingKey(address: message.address, args: args, frame: frame + delta)) {
                return true
            }
        }
        return false
    }

    /// Gửi tới mọi target đang bật. Mỗi target độc lập: một lỗi không chặn target khác.
    func dispatch(_ message: OSCMessage) {
        let targets = enabledTargets()
        for target in targets {
            _ = sender.send(message, to: target)
        }
        if isMonitorActive() {
            monitor.recordOutgoing(
                message,
                targetName: "→",
                timestampNanos: DispatchTime.now().uptimeNanoseconds
            )
        }
    }

    func send(_ message: OSCMessage, to target: OSCTarget) {
        _ = sender.send(message, to: target)
    }
}

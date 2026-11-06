import Foundation
import Darwin
import os

/// Gửi OSC qua UDP. Mỗi target độc lập: một target lỗi không được chặn target khác.
///
/// Dùng một socket POSIX duy nhất + `sendto` cho từng target:
/// - không có thread riêng cho từng target,
/// - lỗi của một lần send chỉ trả về error cho lần đó,
/// - không bao giờ block main thread (gọi từ queue riêng).
public final class OSCSender: @unchecked Sendable {

    public enum SendError: Error, Sendable {
        case socketUnavailable
        case resolveFailed(String)
        case sendFailed(Int32)
    }

    public struct Delivery: Sendable, Equatable {
        public var targetID: UUID
        public var targetName: String
        public var sent: Bool
        public var errorMessage: String?
    }

    private struct ResolvedTarget {
        var address: sockaddr_storage
        var addressLength: socklen_t
    }

    private let queue = DispatchQueue(label: "com.hs.control.osc.send", qos: .userInitiated)
    private var socketFD: Int32 = -1
    private var resolved: [UUID: ResolvedTarget] = [:]

    public init() {}

    deinit {
        if socketFD >= 0 { close(socketFD) }
    }

    // MARK: - Socket

    private func ensureSocket() -> Bool {
        if socketFD >= 0 { return true }
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return false }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))
        // Gửi không chặn: nếu mạng nghẽn, packet bị bỏ thay vì treo engine.
        let flags = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK)
        if flags < 0 {
            close(fd)
            return false
        }
        socketFD = fd
        return true
    }

    /// Gửi message tới một target. Trả về kết quả, không throw ra ngoài để caller không phải bọc try.
    @discardableResult
    public func send(_ message: OSCMessage, to target: OSCTarget, completion: (@Sendable (Delivery) -> Void)? = nil) -> Delivery {
        let payload: Data
        do {
            payload = try OSCEncoder.encode(message)
        } catch {
            return Delivery(targetID: target.id, targetName: target.name, sent: false, errorMessage: "encode: \(error)")
        }
        return sendRaw(payload, to: target, completion: completion)
    }

    @discardableResult
    public func sendRaw(_ payload: Data, to target: OSCTarget, completion: (@Sendable (Delivery) -> Void)? = nil) -> Delivery {
        var delivery = Delivery(targetID: target.id, targetName: target.name, sent: false, errorMessage: nil)

        queue.sync {
            guard ensureSocket() else {
                delivery.errorMessage = "socket unavailable"
                return
            }
            guard let destination = resolve(target) else {
                delivery.errorMessage = "cannot resolve \(target.host)"
                return
            }
            let status = payload.withUnsafeBytes { buffer -> Int in
                var addr = destination.address
                return withUnsafePointer(to: &addr) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                        sendto(socketFD, buffer.baseAddress, buffer.count, 0, sockaddrPointer, destination.addressLength)
                    }
                }
            }
            if status < 0 {
                delivery.errorMessage = "errno \(errno)"
                // Socket có thể đã chết (interface đổi). Đóng để lần sau tạo lại.
                if socketFD >= 0 {
                    close(socketFD)
                    socketFD = -1
                    resolved.removeAll(keepingCapacity: true)
                }
            } else {
                delivery.sent = true
            }
        }

        completion?(delivery)
        return delivery
    }

    /// Gửi song song tới toàn bộ target đang bật. Trả về kết quả từng target.
    @discardableResult
    public func broadcast(_ message: OSCMessage, targets: [OSCTarget]) -> [Delivery] {
        let payload: Data
        do {
            payload = try OSCEncoder.encode(message)
        } catch {
            return targets.map {
                Delivery(targetID: $0.id, targetName: $0.name, sent: false, errorMessage: "encode: \(error)")
            }
        }
        return targets.filter(\.isEnabled).map { sendRaw(payload, to: $0) }
    }

    /// Xoá cache phân giải khi target đổi host/port hoặc khi mạng thay đổi.
    public func invalidateResolution(for targetID: UUID? = nil) {
        queue.async { [weak self] in
            guard let self else { return }
            if let targetID {
                self.resolved.removeValue(forKey: targetID)
            } else {
                self.resolved.removeAll(keepingCapacity: true)
            }
        }
    }

    public func shutdown() {
        queue.sync {
            if socketFD >= 0 {
                close(socketFD)
                socketFD = -1
            }
            resolved.removeAll(keepingCapacity: true)
        }
    }

    // MARK: - Phân giải địa chỉ

    private func resolve(_ target: OSCTarget) -> ResolvedTarget? {
        if let cached = resolved[target.id] { return cached }

        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        hints.ai_protocol = IPPROTO_UDP

        var result: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(target.host, String(target.port), &hints, &result)
        guard status == 0, let info = result else { return nil }
        defer { freeaddrinfo(info) }

        var storage = sockaddr_storage()
        let length = socklen_t(info.pointee.ai_addrlen)
        guard length <= MemoryLayout<sockaddr_storage>.size else { return nil }
        _ = withUnsafeMutablePointer(to: &storage) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                memcpy(sockaddrPointer, info.pointee.ai_addr, Int(length))
            }
        }
        let resolvedTarget = ResolvedTarget(address: storage, addressLength: length)
        resolved[target.id] = resolvedTarget
        return resolvedTarget
    }
}

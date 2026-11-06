import Foundation
import Darwin
import os

/// Nhận OSC qua UDP bằng POSIX socket + dispatch read source.
///
/// Vì sao không dùng NWListener: cần đặt SO_RCVBUF = 8 MB (đúng spec) để không rơi packet
/// khi Resolume bắn telemetry dồn dập, và cần đường đọc zero-allocation cho trường hợp
/// "chỉ đếm rồi bỏ". BSD socket cho phép cả hai; Network.framework thì không.
///
/// Quy tắc hiệu năng (quan trọng nhất của file này):
/// khi REC OFF + Monitor OFF + Learn OFF, packet KHÔNG được decode.
/// Chỉ tăng bộ đếm rồi bỏ — không parse, không tạo String, không log.
public final class OSCReceiver: @unchecked Sendable {

    public struct Stats: Sendable, Equatable {
        public var packets: UInt64
        public var decoded: UInt64
        public var dropped: UInt64
        public var malformed: UInt64
        public var bytes: UInt64
        public var isListening: Bool

        public init(
            packets: UInt64 = 0,
            decoded: UInt64 = 0,
            dropped: UInt64 = 0,
            malformed: UInt64 = 0,
            bytes: UInt64 = 0,
            isListening: Bool = false
        ) {
            self.packets = packets
            self.decoded = decoded
            self.dropped = dropped
            self.malformed = malformed
            self.bytes = bytes
            self.isListening = isListening
        }

        /// Tương thích tên cũ.
        public var connections: Int { isListening ? 1 : 0 }
    }

    public enum ReceiverError: Error, Sendable {
        case invalidPort
        case socketFailed(Int32)
        case bindFailed(Int32, UInt16)
    }

    /// Socket receive buffer 8 MB theo spec.
    public static let receiveBufferBytes = 8 * 1024 * 1024
    /// Datagram UDP tối đa (65507) + headroom.
    private static let datagramCapacity = 65_536

    public typealias MessageHandler = @Sendable (OSCMessage, String) -> Void
    public typealias RawHandler = @Sendable (Data, String) -> Void

    private struct Counters {
        var packets: UInt64 = 0
        var decoded: UInt64 = 0
        var dropped: UInt64 = 0
        var malformed: UInt64 = 0
        var bytes: UInt64 = 0
        var listening = false
    }

    private let queue = DispatchQueue(label: "com.hs.control.osc.receive", qos: .userInteractive)
    private let counters = OSAllocatedUnfairLock(initialState: Counters())
    /// Cổng decode: false = đường nóng chỉ đếm và bỏ.
    private let decodeGate = OSAllocatedUnfairLock(initialState: false)
    private let handlerLock = OSAllocatedUnfairLock<HandlerBox>(initialState: HandlerBox())

    private struct HandlerBox {
        var message: MessageHandler?
        var raw: RawHandler?
    }

    private var socketFD: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var port: UInt16 = 0
    /// Buffer tái sử dụng cho mọi datagram — không cấp phát trong hot path.
    private let buffer: UnsafeMutableRawPointer

    public init() {
        buffer = .allocate(byteCount: Self.datagramCapacity, alignment: 16)
    }

    deinit {
        readSource?.cancel()
        if socketFD >= 0 { close(socketFD) }
        buffer.deallocate()
    }

    // MARK: - Cấu hình

    public func setDecodeEnabled(_ enabled: Bool) {
        decodeGate.withLock { $0 = enabled }
    }

    public var isDecodeEnabled: Bool {
        decodeGate.withLock { $0 }
    }

    public func setHandlers(message: MessageHandler?, raw: RawHandler?) {
        handlerLock.withLock { box in
            box.message = message
            box.raw = raw
        }
    }

    public func stats() -> Stats {
        counters.withLock { c in
            Stats(
                packets: c.packets,
                decoded: c.decoded,
                dropped: c.dropped,
                malformed: c.malformed,
                bytes: c.bytes,
                isListening: c.listening
            )
        }
    }

    // MARK: - Vòng đời

    public func start(port: UInt16) throws {
        guard port > 0 else { throw ReceiverError.invalidPort }

        let box = StartupBox()
        let semaphore = DispatchSemaphore(value: 0)
        queue.async { [weak self] in
            guard let self else { semaphore.signal(); return }
            do {
                try self.startOnQueue(port: port)
            } catch {
                box.set(error)
            }
            semaphore.signal()
        }
        semaphore.wait()
        if let error = box.error() { throw error }
    }

    private func startOnQueue(port: UInt16) throws {
        stopOnQueue()

        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw ReceiverError.socketFailed(errno) }

        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &reuse, socklen_t(MemoryLayout<Int32>.size))

        // 8 MB receive buffer. Kernel có thể clamp xuống giá trị tối đa của hệ thống.
        var rcvbuf = Int32(Self.receiveBufferBytes)
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &rcvbuf, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = INADDR_ANY

        let bindStatus = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindStatus == 0 else {
            let code = errno
            close(fd)
            throw ReceiverError.bindFailed(code, port)
        }

        // Non-blocking để vòng đọc tự thoát khi hết datagram.
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.drainSocket() }
        source.setCancelHandler { close(fd) }
        source.resume()

        socketFD = fd
        readSource = source
        self.port = port
        counters.withLock { $0.listening = true }
    }

    public func stop() {
        let semaphore = DispatchSemaphore(value: 0)
        queue.async { [weak self] in
            self?.stopOnQueue()
            semaphore.signal()
        }
        semaphore.wait()
    }

    private func stopOnQueue() {
        counters.withLock { $0.listening = false }
        if let source = readSource {
            source.cancel()
            readSource = nil
        }
        // cancel handler đóng fd.
        socketFD = -1
        port = 0
    }

    // MARK: - Hot path

    /// Đọc hết datagram đang chờ. Không cấp phát khi gate tắt.
    private func drainSocket() {
        guard socketFD >= 0 else { return }
        // Drain tới khi cạn (EAGAIN) nhưng có ngân sách thời gian: burst lớn không bị bỏ
        // packet vì giới hạn số datagram mỗi lần wake, mà queue vẫn không bị giữ quá lâu.
        let budget = DispatchTime.now().uptimeNanoseconds + 8_000_000 // 8 ms
        var processedInWake = 0
        while true {
            if processedInWake % 256 == 0,
               DispatchTime.now().uptimeNanoseconds > budget { return }
            processedInWake += 1
            var sourceAddress = sockaddr_storage()
            var addressLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let received = withUnsafeMutablePointer(to: &sourceAddress) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                    recvfrom(socketFD, buffer, Self.datagramCapacity, 0, sockaddrPointer, &addressLength)
                }
            }
            if received < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK { return }
                return
            }
            if received == 0 { continue }

            let gate = decodeGate.withLock { $0 }
            counters.withLock { c in
                c.packets &+= 1
                c.bytes &+= UInt64(received)
                if !gate { c.dropped &+= 1 }
            }
            // Gate tắt: kết thúc tại đây. Không Data, không String, không parse.
            guard gate else { continue }

            let data = Data(bytes: buffer, count: received)
            let source = Self.sourceString(from: sourceAddress)
            process(data: data, source: source)
        }
    }

    private func process(data: Data, source: String) {
        let handlers = handlerLock.withLock { $0 }
        handlers.raw?(data, source)

        let decoded: OSCDecoder.Decoded
        do {
            decoded = try OSCDecoder.decode(data)
        } catch {
            counters.withLock { $0.malformed &+= 1 }
            return
        }

        let messages: [OSCMessage]
        switch decoded {
        case .message(let message):
            messages = [message]
        case .bundle(let bundle):
            messages = bundle.flattened()
        }
        guard !messages.isEmpty else { return }
        counters.withLock { $0.decoded &+= UInt64(messages.count) }

        guard let handler = handlers.message else { return }
        for message in messages { handler(message, source) }
    }

    /// Chỉ gọi khi decode — gate tắt không tốn chi phí format địa chỉ.
    private static func sourceString(from storage: sockaddr_storage) -> String {
        var address = storage
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        var portBuffer = [CChar](repeating: 0, count: Int(NI_MAXSERV))
        let status = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                getnameinfo(
                    sockaddrPointer,
                    socklen_t(MemoryLayout<sockaddr_storage>.size),
                    &host,
                    socklen_t(host.count),
                    &portBuffer,
                    socklen_t(portBuffer.count),
                    NI_NUMERICHOST | NI_NUMERICSERV
                )
            }
        }
        guard status == 0 else { return "?" }
        return "\(Self.trimmed(host)):\(Self.trimmed(portBuffer))"
    }

    /// C buffer -> String, cắt tại NUL đầu tiên. `String(cString:)` đã deprecated.
    private static func trimmed(_ buffer: [CChar]) -> String {
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Chuyển lỗi khởi động từ queue sang caller mà không dùng biến capture.
    private final class StartupBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: (any Error)?

        func set(_ error: any Error) {
            lock.lock()
            defer { lock.unlock() }
            stored = error
        }

        func error() -> (any Error)? {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
    }
}

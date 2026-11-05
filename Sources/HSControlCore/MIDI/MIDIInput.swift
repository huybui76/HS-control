import Foundation
import CoreMIDI
import os

public enum MIDIEventKind: Sendable, Equatable {
    case noteOn(note: Int, velocity: Int)
    case noteOff(note: Int, velocity: Int)
    case controlChange(controller: Int, value: Int)
}

/// Một sự kiện MIDI kèm thời điểm monotonic.
public struct MIDIEvent: Sendable, Equatable {
    public var kind: MIDIEventKind
    public var channel: Int
    public var timestampNanos: UInt64

    public init(kind: MIDIEventKind, channel: Int, timestampNanos: UInt64) {
        self.kind = kind
        self.channel = channel
        self.timestampNanos = timestampNanos
    }

    /// Khoá duy nhất cho một phím: note + channel.
    public var key: String {
        switch kind {
        case .noteOn(let note, _), .noteOff(let note, _): return "n\(note)c\(channel)"
        case .controlChange(let controller, _): return "cc\(controller)c\(channel)"
        }
    }
}

public struct MIDIDeviceInfo: Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var manufacturer: String
    public var isOnline: Bool

    public init(id: String, name: String, manufacturer: String, isOnline: Bool) {
        self.id = id
        self.name = name
        self.manufacturer = manufacturer
        self.isOnline = isOnline
    }
}

/// MIDI input qua CoreMIDI, có xử lý hotplug.
///
/// Quy tắc cứng: khi thiết bị bị rút trong lúc Note đang giữ, phải phát Note Off
/// cho mọi note đang mở — không để "stuck piano note".
public final class MIDIInput: @unchecked Sendable {

    // @unchecked Sendable: state bảo vệ bằng `lock`; CoreMIDI callback chỉ đọc/ghi qua lock.

    public enum InputError: Error, Sendable {
        case clientCreateFailed(OSStatus)
        case portCreateFailed(OSStatus)
        case sourceConnectFailed(OSStatus)
    }

    private let lock = NSLock()
    private var client = MIDIClientRef()
    private var inputPort = MIDIPortRef()
    private var connectedSources: [MIDIEndpointRef: MIDIDeviceInfo] = [:]
    private var activeNoteKeys: Set<String> = []
    /// Khoá note đang mở theo channel/note để phát Note Off khi rút thiết bị.
    private var openNotes: [String: (channel: Int, note: Int)] = [:]

    private var eventHandler: (@Sendable (MIDIEvent) -> Void)?
    private var deviceHandler: (@Sendable ([MIDIDeviceInfo]) -> Void)?

    public init() {}

    deinit {
        shutdown()
    }

    // MARK: - Vòng đời

    public func setHandlers(
        events: (@Sendable (MIDIEvent) -> Void)?,
        devices: (@Sendable ([MIDIDeviceInfo]) -> Void)? = nil
    ) {
        lock.lock()
        eventHandler = events
        deviceHandler = devices
        lock.unlock()
    }

    public func start() throws {
        lock.lock()
        guard client == 0 else {
            lock.unlock()
            return
        }
        lock.unlock()

        let clientName = "HS CONTROL" as CFString
        var newClient = MIDIClientRef()
        let clientStatus = MIDIClientCreateWithBlock(clientName, &newClient) { [weak self] notification in
            self?.handleSetupNotification(notification)
        }
        guard clientStatus == noErr else { throw InputError.clientCreateFailed(clientStatus) }

        var newPort = MIDIPortRef()
        let portStatus = MIDIInputPortCreateWithProtocol(
            newClient,
            "HS CONTROL In" as CFString,
            ._1_0,
            &newPort
        ) { [weak self] eventList, _ in
            self?.handleEventList(eventList)
        }
        guard portStatus == noErr else {
            MIDIClientDispose(newClient)
            throw InputError.portCreateFailed(portStatus)
        }

        lock.lock()
        client = newClient
        inputPort = newPort
        lock.unlock()

        connectAllSources()
        publishDevices()
    }

    public func shutdown() {
        lock.lock()
        let currentClient = client
        let currentPort = inputPort
        let sources = connectedSources
        client = 0
        inputPort = 0
        connectedSources.removeAll()
        openNotes.removeAll()
        activeNoteKeys.removeAll()
        lock.unlock()

        // Phát Note Off trước khi ngắt để không treo note.
        releaseAllNotes()

        for (endpoint, _) in sources {
            MIDIPortDisconnectSource(currentPort, endpoint)
        }
        if currentPort != 0 { MIDIPortDispose(currentPort) }
        if currentClient != 0 { MIDIClientDispose(currentClient) }
    }

    /// Thiết bị đang kết nối.
    public func devices() -> [MIDIDeviceInfo] {
        lock.lock()
        defer { lock.unlock() }
        return connectedSources.values.sorted { $0.name < $1.name }
    }

    // MARK: - Kết nối source

    private func connectAllSources() {
        let count = MIDIGetNumberOfSources()
        for index in 0..<count {
            let source = MIDIGetSource(index)
            guard source != 0 else { continue }
            connect(source: source)
        }
    }

    private func connect(source: MIDIEndpointRef) {
        lock.lock()
        let currentPort = inputPort
        let alreadyConnected = connectedSources[source] != nil
        let info = Self.deviceInfo(for: source, online: true)
        lock.unlock()

        guard currentPort != 0, !alreadyConnected else { return }
        let status = MIDIPortConnectSource(currentPort, source, nil)
        guard status == noErr else { return }

        lock.lock()
        connectedSources[source] = info
        lock.unlock()
    }

    private func disconnect(source: MIDIEndpointRef) {
        lock.lock()
        let currentPort = inputPort
        let info = connectedSources.removeValue(forKey: source)
        // Rút thiết bị: nhả toàn bộ note đang mở để không treo piano.
        let pending = openNotes
        openNotes.removeAll()
        activeNoteKeys.removeAll()
        lock.unlock()

        if currentPort != 0 { MIDIPortDisconnectSource(currentPort, source) }
        if info != nil {
            for (_, note) in pending {
                emit(MIDIEvent(
                    kind: .noteOff(note: note.note, velocity: 0),
                    channel: note.channel,
                    timestampNanos: DispatchTime.now().uptimeNanoseconds
                ))
            }
        }
    }

    private func handleSetupNotification(_ notification: UnsafePointer<MIDINotification>) {
        let messageID = notification.pointee.messageID
        switch messageID {
        case .msgSetupChanged:
            // Kết nối lại toàn bộ: đơn giản và đúng sau mọi thay đổi thiết bị.
            let count = MIDIGetNumberOfSources()
            var present: Set<MIDIEndpointRef> = []
            for index in 0..<count {
                let source = MIDIGetSource(index)
                guard source != 0 else { continue }
                present.insert(source)
                connect(source: source)
            }
            lock.lock()
            let stale = connectedSources.keys.filter { !present.contains($0) }
            lock.unlock()
            for source in stale { disconnect(source: source) }
            publishDevices()
        case .msgObjectRemoved:
            // Cần cast sang MIDIObjectAddRemoveNotification để đọc endpoint bị xoá.
            let removePointer = UnsafeRawPointer(notification)
                .assumingMemoryBound(to: MIDIObjectAddRemoveNotification.self)
            let endpoint = MIDIEndpointRef(removePointer.pointee.child)
            if endpoint != 0 { disconnect(source: endpoint) }
            publishDevices()
        default:
            break
        }
    }

    private func publishDevices() {
        let list = devices()
        lock.lock()
        let handler = deviceHandler
        lock.unlock()
        handler?(list)
    }

    private static func deviceInfo(for source: MIDIEndpointRef, online: Bool) -> MIDIDeviceInfo {
        var name = ""
        var manufacturer = ""
        if let cfName = getStringProperty(source, kMIDIPropertyDisplayName) { name = cfName }
        if let cfManufacturer = getStringProperty(source, kMIDIPropertyManufacturer) { manufacturer = cfManufacturer }
        return MIDIDeviceInfo(
            id: String(source),
            name: name.isEmpty ? "MIDI \(source)" : name,
            manufacturer: manufacturer,
            isOnline: online
        )
    }

    private static func getStringProperty(_ object: MIDIObjectRef, _ property: CFString) -> String? {
        var value: Unmanaged<CFString>?
        let status = MIDIObjectGetStringProperty(object, property, &value)
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    // MARK: - Nhận sự kiện

    /// MIDI 1.0 UMP: word0 = mt(4) group(4) status(4) channel(4) data1(8) data2(8).
    private func handleEventList(_ eventList: UnsafePointer<MIDIEventList>) {
        let list = eventList.pointee
        var packet = list.packet
        for _ in 0..<list.numPackets {
            let wordCount = Int(packet.wordCount)
            withUnsafeBytes(of: packet.words) { rawBuffer in
                let words = rawBuffer.bindMemory(to: UInt32.self)
                var index = 0
                while index < wordCount {
                    let word = words[index]
                    let messageType = (word >> 28) & 0xF
                    // MIDI 1.0 Channel Voice = 2; mỗi message chiếm 1 word.
                    if messageType == 2 {
                        parseUMPChannelVoice(word)
                        index += 1
                    } else {
                        // MT 4 (MIDI 2.0 Channel Voice) dùng 2 word; loại khác bỏ qua an toàn.
                        index += (messageType == 4) ? 2 : 1
                    }
                }
            }
            packet = MIDIEventPacketNext(&packet).pointee
        }
    }

    private func parseUMPChannelVoice(_ word: UInt32) {
        let status = UInt8((word >> 20) & 0xF)
        let channel = Int((word >> 16) & 0xF) + 1
        let data1 = Int((word >> 8) & 0x7F)
        let data2 = Int(word & 0x7F)
        let now = DispatchTime.now().uptimeNanoseconds

        switch status {
        case 0x9 where data2 > 0:
            trackNoteOn(key: "n\(data1)c\(channel)", channel: channel, note: data1)
            emit(MIDIEvent(kind: .noteOn(note: data1, velocity: data2), channel: channel, timestampNanos: now))
        case 0x9, 0x8:
            trackNoteOff(key: "n\(data1)c\(channel)")
            emit(MIDIEvent(kind: .noteOff(note: data1, velocity: data2), channel: channel, timestampNanos: now))
        case 0xB:
            emit(MIDIEvent(kind: .controlChange(controller: data1, value: data2), channel: channel, timestampNanos: now))
        default:
            break
        }
    }

    private func trackNoteOn(key: String, channel: Int, note: Int) {
        lock.lock()
        defer { lock.unlock() }
        openNotes[key] = (channel, note)
        activeNoteKeys.insert(key)
    }

    private func trackNoteOff(key: String) {
        lock.lock()
        defer { lock.unlock() }
        openNotes.removeValue(forKey: key)
        activeNoteKeys.remove(key)
    }

    /// Nhả mọi note đang mở (dùng khi dừng REC, đổi Bài, app thoát).
    public func releaseAllNotes() {
        lock.lock()
        let pending = openNotes
        openNotes.removeAll()
        activeNoteKeys.removeAll()
        lock.unlock()

        let now = DispatchTime.now().uptimeNanoseconds
        for (_, note) in pending {
            emit(MIDIEvent(kind: .noteOff(note: note.note, velocity: 0), channel: note.channel, timestampNanos: now))
        }
    }

    private func emit(_ event: MIDIEvent) {
        lock.lock()
        let handler = eventHandler
        lock.unlock()
        handler?(event)
    }
}

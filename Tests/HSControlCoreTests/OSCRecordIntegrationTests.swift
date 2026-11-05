import Testing
import Foundation
import Darwin
@testable import HSControlCore

/// Tích hợp OSC -> REC: receiver thật, filter thật, Recorder thật.
@Suite("OSC record integration", .serialized)
struct OSCRecordIntegrationTests {

    private func freePort() -> UInt16 { UInt16.random(in: 41_000...59_000) }

    private func send(_ payloads: [Data], port: UInt16) throws {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        #expect(fd >= 0)
        defer { close(fd) }

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")

        for payload in payloads {
            _ = payload.withUnsafeBytes { buffer -> Int in
                withUnsafePointer(to: &address) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                        sendto(fd, buffer.baseAddress, buffer.count, 0, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }
    }

    @Test("Resolume connect -> cue tại frame hiện tại, telemetry bị bỏ")
    func recordsOnlyConnect() throws {
        let port = freePort()
        let receiver = OSCReceiver()
        receiver.setDecodeEnabled(true)
        let recorder = Recorder()
        let folderBox = FolderBox()
        var folder = Folder(name: "Bài")
        folderBox.set(folder)
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)

        let startFrame: Int = 90
        receiver.setHandlers(message: { message, _ in
            var current = folderBox.value
            _ = recorder.ingest(
                folder: &current,
                message: message,
                frame: startFrame,
                laneName: nil
            )
            folderBox.set(current)
        }, raw: nil)
        try receiver.start(port: port)
        defer { receiver.stop() }

        // 1 connect + nhiều telemetry.
        var payloads: [Data] = []
        payloads.append(try OSCEncoder.encode(OSCMessage(
            address: "/composition/layers/2/clips/5/connect",
            args: [.int(1)]
        )))
        for index in 0..<200 {
            payloads.append(try OSCEncoder.encode(OSCMessage(
                address: "/composition/layers/2/clips/5/position",
                args: [.float(Float(index) / 200)]
            )))
        }

        try send(payloads, port: port)
        var waited = 0
        while receiver.stats().decoded < UInt64(payloads.count), waited < 3_000 {
            Thread.sleep(forTimeInterval: 0.01)
            waited += 10
        }

        let stored = folderBox.value
        #expect(stored.placements.count == 1, "Chỉ connect được ghi: \(stored.placements.count)")
        #expect(stored.placements.first?.frame == startFrame)
        #expect(stored.cues.first?.address == "/composition/layers/2/clips/5/connect")
    }

    @Test("Preset all bỏ telemetry nhưng ghi connect")
    func allPresetSkipsNoise() throws {
        let port = freePort()
        let receiver = OSCReceiver()
        receiver.setDecodeEnabled(true)
        let recorder = Recorder()
        recorder.filterPreset = .all
        let folderBox = FolderBox()
        var folder = Folder(name: "Bài")
        folderBox.set(folder)
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)

        receiver.setHandlers(message: { message, _ in
            var current = folderBox.value
            _ = recorder.ingest(folder: &current, message: message, frame: 10, laneName: nil)
            folderBox.set(current)
        }, raw: nil)
        try receiver.start(port: port)
        defer { receiver.stop() }

        let addresses = [
            "/composition/layers/1/clips/1/connect",
            "/composition/layers/1/clips/1/position",
            "/composition/layers/1/clips/1/speed",
            "/composition/layers/1/clips/1/values",
            "/composition/master/masterfader"
        ]
        let payloads = try addresses.map { try OSCEncoder.encode(OSCMessage(address: $0, args: [.float(0)])) }
        try send(payloads, port: port)

        var waited = 0
        while receiver.stats().decoded < UInt64(payloads.count), waited < 3_000 {
            Thread.sleep(forTimeInterval: 0.01)
            waited += 10
        }

        #expect(folderBox.value.placements.count == 1)
    }
}

/// Bọc Folder để callback receiver (background) và test thread cùng đọc/ghi an toàn.
final class FolderBox: @unchecked Sendable {
    private let lock = NSLock()
    private var folder = Folder(name: "?")

    var value: Folder {
        lock.lock()
        defer { lock.unlock() }
        return folder
    }

    func set(_ value: Folder) {
        lock.lock()
        defer { lock.unlock() }
        folder = value
    }
}

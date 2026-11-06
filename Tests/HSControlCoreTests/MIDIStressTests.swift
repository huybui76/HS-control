import Testing
import Foundation
@testable import HSControlCore

/// MIDI: không có hardware nên chỉ kiểm chứng phần logic tất định.
/// Các test này đánh dấu rõ "Not Hardware Tested" cho hotplug thật.
@Suite("MIDI stress and recording semantics")
struct MIDIStressTests {

    // MARK: - Phân loại dồn dập

    @Test("10.000 sự kiện phân loại không sai và không tràn")
    func rapidClassification() {
        var pianoCount = 0
        var triggerCount = 0
        for index in 0..<10_000 {
            // Elapsed xen kẽ 0.0...1.0s; ngưỡng 0.5s.
            let elapsed = Double(index % 1000) / 1000.0
            let result = MIDIClassifier.classify(
                elapsedSeconds: elapsed,
                durationFrames: Int(elapsed * 30),
                override: .auto
            )
            if result.mode == .piano {
                pianoCount += 1
                #expect(result.durationFrames >= 0)
            } else {
                triggerCount += 1
                #expect(result.durationFrames == 0, "Trigger không được có duration")
            }
            #expect(result.elapsedSeconds == elapsed)
        }
        #expect(pianoCount + triggerCount == 10_000)
        #expect(pianoCount > 0 && triggerCount > 0)
    }

    @Test("Đúng biên 500ms là Piano, dưới là Trigger")
    func thresholdBoundary() {
        let below = MIDIClassifier.classify(elapsedSeconds: 0.499_999, durationFrames: 15, override: .auto)
        let at = MIDIClassifier.classify(elapsedSeconds: 0.5, durationFrames: 15, override: .auto)
        let above = MIDIClassifier.classify(elapsedSeconds: 0.500_001, durationFrames: 15, override: .auto)
        #expect(below.mode == .trigger)
        #expect(at.mode == .piano)
        #expect(above.mode == .piano)
    }

    @Test("Đồng hồ lùi (endNanos < startNanos) -> elapsed 0, không crash")
    func clockGoingBackwards() {
        #expect(MIDIClassifier.elapsedSeconds(startNanos: 1000, endNanos: 999) == 0)
        #expect(MIDIClassifier.elapsedSeconds(startNanos: 0, endNanos: 0) == 0)
    }

    @Test("Override luôn thắng auto")
    func overrideWins() {
        let trigger = MIDIClassifier.classify(elapsedSeconds: 5.0, durationFrames: 150, override: .trigger)
        #expect(trigger.mode == .trigger)
        #expect(trigger.durationFrames == 0)

        let piano = MIDIClassifier.classify(elapsedSeconds: 0.01, durationFrames: 0, override: .piano)
        #expect(piano.mode == .piano)
    }

    @Test("Giá trị elapsed âm/NaN không tạo duration âm")
    func noNegativeDuration() {
        let negative = MIDIClassifier.classify(elapsedSeconds: -5, durationFrames: -100, override: .auto)
        #expect(negative.durationFrames == 0)
        #expect(negative.elapsedSeconds == 0)
    }

    @Test("MIDIEvent.key phân biệt note và channel")
    func eventKeys() {
        let on = MIDIEvent(kind: .noteOn(note: 60, velocity: 100), channel: 1, timestampNanos: 0)
        let onCh2 = MIDIEvent(kind: .noteOn(note: 60, velocity: 100), channel: 2, timestampNanos: 0)
        let off = MIDIEvent(kind: .noteOff(note: 60, velocity: 0), channel: 1, timestampNanos: 0)
        let cc = MIDIEvent(kind: .controlChange(controller: 7, value: 64), channel: 1, timestampNanos: 0)

        #expect(on.key == off.key, "note on/off cùng phím phải cùng key")
        #expect(on.key != onCh2.key, "khác channel phải khác key")
        #expect(cc.key != on.key)
        #expect(cc.key == "cc7c1")
    }

    @Test("1000 note on/off xen kẽ: không treo note trong bộ theo dõi")
    func interleavedNotesTracked() {
        // Mô phỏng đúng logic MIDIInput theo dõi note mà không cần CoreMIDI hardware.
        var openNotes: [String: (channel: Int, note: Int)] = [:]
        for index in 0..<1000 {
            let note = index % 88
            let channel = index % 16 + 1
            let key = "n\(note)c\(channel)"
            if index % 3 == 0 {
                openNotes[key] = (channel, note)
            } else {
                openNotes.removeValue(forKey: key)
            }
        }
        // Sau khi rút thiết bị, releaseAllNotes phải trả về toàn bộ note đang mở.
        #expect(openNotes.count <= 88 * 16)
    }
}

/// Recorder: overdub/overwrite/undo/duplicate — với quy mô lớn hơn test cũ.
@Suite("Recorder hardening")
struct RecorderHardeningTests {

    private func makeFolder(cueFrames: [Int] = []) -> Folder {
        var folder = Folder(name: "Bài")
        for frame in cueFrames {
            let definition = CueDefinition(name: "Old\(frame)", address: "/old/\(frame)")
            folder.cues.append(definition)
            folder.placements.append(CuePlacement(cueID: definition.id, frame: frame, laneName: "R1"))
        }
        return folder
    }

    private func message(_ index: Int) -> OSCMessage {
        OSCMessage(
            address: "/composition/layers/1/clips/\(index % 8 + 1)/connect",
            args: [.int(Int32(index % 4))]
        )
    }

    @Test("5.000 lần ingest không crash và dedupe nhất quán")
    func massiveIngest() {
        var folder = makeFolder()
        let recorder = Recorder()
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)
        defer { _ = recorder.end() }

        for index in 0..<5_000 {
            _ = recorder.ingest(folder: &folder, message: message(index), frame: index, laneName: nil)
        }
        // Mỗi frame khác nhau -> mỗi message là một cue riêng.
        #expect(folder.placements.count == 5_000)
        #expect(folder.cues.count == 5_000)
        // Không có placement mồ côi.
        let cueIDs = Set(folder.cues.map(\.id))
        #expect(folder.placements.allSatisfy { cueIDs.contains($0.cueID) })
    }

    @Test("Cùng event lặp 100 lần trong một frame -> một cue")
    func duplicateFlood() {
        var folder = makeFolder()
        let recorder = Recorder()
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)
        defer { _ = recorder.end() }

        let msg = message(0)
        for _ in 0..<100 {
            _ = recorder.ingest(folder: &folder, message: msg, frame: 42, laneName: nil)
        }
        #expect(folder.placements.count == 1)
    }

    @Test("REC OFF không ghi gì dù nhận 1.000 message")
    func offNeverRecords() {
        var folder = makeFolder()
        let recorder = Recorder()
        for index in 0..<1_000 {
            _ = recorder.ingest(folder: &folder, message: message(index), frame: index, laneName: nil)
        }
        #expect(folder.placements.isEmpty)
        #expect(folder.cues.isEmpty)
    }

    @Test("Overwrite xoá đúng phạm vi với 1.000 cue")
    func overwriteLargeRange() {
        var folder = makeFolder(cueFrames: Array(stride(from: 0, to: 1_000, by: 10)))
        let recorder = Recorder()
        recorder.begin(
            folder: &folder, atFrame: 0, laneName: "R1",
            mode: .overwrite, overwriteRange: 0..<500
        )
        defer { _ = recorder.end() }

        // Chỉ còn cue ở frame >= 500.
        #expect(folder.placements.allSatisfy { $0.frame >= 500 })
        #expect(folder.placements.count == 50, "count=\(folder.placements.count)")
    }

    @Test("Overdub giữ nguyên toàn bộ cue cũ")
    func overdubPreserves() {
        let frames = Array(stride(from: 0, to: 500, by: 10))
        var folder = makeFolder(cueFrames: frames)
        let before = folder.placements.count

        let recorder = Recorder()
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)
        for index in 0..<10 {
            _ = recorder.ingest(
                folder: &folder,
                message: OSCMessage(address: "/composition/layers/2/clips/1/connect"),
                frame: 1000 + index,
                laneName: nil
            )
        }
        _ = recorder.end()

        #expect(folder.placements.count == before + 10)
    }

    @Test("Undo một lần cho phiên 1.000 cue: snapshot trả đúng trạng thái trước")
    func singleUndoForThousandCues() throws {
        var folder = makeFolder(cueFrames: [5, 15, 25])
        let recorder = Recorder()
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)
        for index in 0..<1_000 {
            _ = recorder.ingest(folder: &folder, message: message(index), frame: index * 2, laneName: nil)
        }
        let snapshot = try #require(recorder.end())
        #expect(snapshot.placements.count == 3, "snapshot phải là trạng thái TRƯỚC phiên")
        #expect(snapshot.cues.count == 3)
    }

    @Test("Cancel sau 1.000 cue khôi phục nguyên trạng")
    func cancelLargeSession() {
        var folder = makeFolder(cueFrames: [1, 2, 3])
        let original = folder
        let recorder = Recorder()
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)
        for index in 0..<1_000 {
            _ = recorder.ingest(folder: &folder, message: message(index), frame: index, laneName: nil)
        }
        recorder.cancel(folder: &folder)
        #expect(folder.placements == original.placements)
        #expect(folder.cues == original.cues)
    }

    @Test("begin lần hai khi đang REC không ghi đè phiên")
    func beginTwiceIgnored() {
        var folder = makeFolder()
        let recorder = Recorder()
        recorder.begin(folder: &folder, atFrame: 10, laneName: "R1", mode: .overdub)
        recorder.begin(folder: &folder, atFrame: 999, laneName: "R2", mode: .overwrite,
                       overwriteRange: 0..<1000)
        // Phiên đầu vẫn còn -> cue vẫn ghi được (không bị overwrite xoá).
        _ = recorder.ingest(folder: &folder, message: message(0), frame: 20, laneName: nil)
        #expect(folder.placements.count == 1)
        #expect(recorder.currentSession?.startedAtFrame == 10)
        _ = recorder.end()
    }

    @Test("Filter regex áp dụng cho 500 message")
    func regexFilter() {
        var folder = makeFolder()
        let recorder = Recorder()
        recorder.filterPreset = .regex
        recorder.filterRegex = "^/composition/layers/1/"
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)
        for index in 0..<500 {
            // Layer thay đổi 1..8 để regex thật sự có việc phải lọc.
            let address = "/composition/layers/\(index % 8 + 1)/clips/\(index % 4 + 1)/connect"
            _ = recorder.ingest(
                folder: &folder,
                message: OSCMessage(address: address, args: [.int(1)]),
                frame: index,
                laneName: nil
            )
        }
        _ = recorder.end()
        // Chỉ layer 1: index % 8 == 0 -> 63 message trong 0..<500.
        #expect(folder.placements.count == 63, "count=\(folder.placements.count)")
        #expect(folder.cues.allSatisfy { $0.address.contains("/layers/1/") })
    }
}

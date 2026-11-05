import Testing
import Foundation
@testable import HSControlCore

@Suite("CueScheduler")
struct CueSchedulerTests {

    private func flatCue(frame: Int, id: UUID = UUID(), mode: CueMode = .trigger, duration: Int = 0) -> FlatCue {
        let definition = CueDefinition(name: "C", address: "/x", args: [], mode: mode)
        let placement = CuePlacement(cueID: definition.id, frame: frame, durationFrames: duration, laneName: "R1")
        return FlatCue(placement: placement, definition: definition)
    }

    @Test("Fire cue đến hạn đúng một lần")
    func firesOnce() {
        var scheduler = CueScheduler()
        let cue = flatCue(frame: 100)
        let first = scheduler.dueCues([cue], at: 100)
        #expect(first.count == 1)
        let second = scheduler.dueCues([cue], at: 105)
        #expect(second.isEmpty)
    }

    @Test("Không chase cue đã qua")
    func noChase() {
        var scheduler = CueScheduler()
        let cues = [flatCue(frame: 10), flatCue(frame: 20), flatCue(frame: 30)]
        // Nhảy thẳng tới 1000: KHÔNG được bắn cue 10/20/30.
        scheduler.seek(to: 1000, cues: cues)
        let due = scheduler.dueCues(cues, at: 1000)
        #expect(due.isEmpty)
    }

    @Test("Seek đúng frame cue vẫn fire")
    func seekExactFrameFires() {
        var scheduler = CueScheduler()
        let cue = flatCue(frame: 500)
        scheduler.seek(to: 500, cues: [cue])
        let due = scheduler.dueCues([cue], at: 500)
        #expect(due.count == 1)
    }

    @Test("Seek trước cue rồi chạy tới vẫn fire")
    func seekBeforeThenAdvance() {
        var scheduler = CueScheduler()
        let cue = flatCue(frame: 500)
        scheduler.seek(to: 400, cues: [cue])
        #expect(scheduler.dueCues([cue], at: 400).isEmpty)
        #expect(scheduler.dueCues([cue], at: 500).count == 1)
    }

    @Test("Cue bị disable không fire")
    func disabledNeverFires() {
        var scheduler = CueScheduler()
        var definition = CueDefinition(name: "C", address: "/x")
        let placement = CuePlacement(cueID: definition.id, frame: 0, laneName: "R1", isEnabled: false)
        let cue = FlatCue(placement: placement, definition: definition)
        definition.name = "C"
        #expect(scheduler.dueCues([cue], at: 100).isEmpty)
    }

    @Test("Piano release đúng start + duration")
    func pianoRelease() {
        var scheduler = CueScheduler()
        let cue = flatCue(frame: 100, mode: .piano, duration: 30)
        _ = scheduler.dueCues([cue], at: 100)
        scheduler.openPiano(cue)
        #expect(scheduler.dueReleases([cue], at: 110).isEmpty)
        #expect(scheduler.dueReleases([cue], at: 130).count == 1)
        // Release chỉ một lần.
        #expect(scheduler.dueReleases([cue], at: 200).isEmpty)
    }

    @Test("Binary search lowerBound")
    func lowerBound() {
        let cues = [flatCue(frame: 10), flatCue(frame: 20), flatCue(frame: 30), flatCue(frame: 40)]
        #expect(CueScheduler.lowerBound(cues, frame: 0) == 0)
        #expect(CueScheduler.lowerBound(cues, frame: 20) == 1)
        #expect(CueScheduler.lowerBound(cues, frame: 25) == 2)
        #expect(CueScheduler.lowerBound(cues, frame: 100) == 4)
    }

    @Test("Sắp xếp giữ thứ tự frame tăng")
    func flatSorting() {
        let lane = Lane(name: "R1", kind: .record)
        var folder = Folder(name: "Bài", lanes: [lane])
        let cue1 = CueDefinition(name: "A", address: "/a")
        let cue2 = CueDefinition(name: "B", address: "/b")
        folder.cues = [cue1, cue2]
        folder.placements = [
            CuePlacement(cueID: cue2.id, frame: 200, laneName: "R1"),
            CuePlacement(cueID: cue1.id, frame: 100, laneName: "R1")
        ]
        let flat = folder.flattenedCues()
        #expect(flat.count == 2)
        #expect(flat[0].placement.frame == 100)
        #expect(flat[1].placement.frame == 200)
    }
}

@Suite("Recorder")
struct RecorderTests {

    @Test("REC chưa bật thì không ghi")
    func notRecording() {
        var folder = Folder(name: "B")
        let recorder = Recorder()
        let placement = recorder.ingest(
            folder: &folder,
            message: OSCMessage(address: "/composition/layers/1/clips/1/connect"),
            frame: 10,
            laneName: "R1"
        )
        #expect(placement == nil)
        #expect(folder.placements.isEmpty)
    }

    @Test("Ghi cue đúng filter connect")
    func recordsConnect() {
        var folder = Folder(name: "B")
        let recorder = Recorder()
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)
        let placement = recorder.ingest(
            folder: &folder,
            message: OSCMessage(address: "/composition/layers/1/clips/1/connect"),
            frame: 42,
            laneName: nil
        )
        #expect(placement?.frame == 42)
        #expect(folder.placements.count == 1)
    }

    @Test("Telemetry không được ghi")
    func ignoresTelemetry() {
        var folder = Folder(name: "B")
        let recorder = Recorder()
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)
        _ = recorder.ingest(
            folder: &folder,
            message: OSCMessage(address: "/composition/layers/1/clips/1/position", args: [.float(0.5)]),
            frame: 42,
            laneName: nil
        )
        #expect(folder.placements.isEmpty)
    }

    @Test("Dedupe cùng address + args + frame")
    func dedupe() {
        var folder = Folder(name: "B")
        let recorder = Recorder()
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)
        let message = OSCMessage(address: "/composition/layers/1/clips/1/connect", args: [.int(1)])
        _ = recorder.ingest(folder: &folder, message: message, frame: 42, laneName: nil)
        _ = recorder.ingest(folder: &folder, message: message, frame: 42, laneName: nil)
        #expect(folder.placements.count == 1)
    }

    @Test("Overdub giữ cue cũ")
    func overdubKeeps() {
        var folder = Folder(name: "B")
        let existing = CueDefinition(name: "Old", address: "/old")
        folder.cues = [existing]
        folder.placements = [CuePlacement(cueID: existing.id, frame: 10, laneName: "R1")]

        let recorder = Recorder()
        recorder.begin(folder: &folder, atFrame: 10, laneName: "R1", mode: .overdub)
        _ = recorder.ingest(
            folder: &folder,
            message: OSCMessage(address: "/composition/layers/1/clips/2/connect"),
            frame: 20,
            laneName: nil
        )
        #expect(folder.placements.count == 2)
    }

    @Test("Overwrite xoá một lần trong phạm vi")
    func overwriteClearsOnce() {
        var folder = Folder(name: "B")
        let existing = CueDefinition(name: "Old", address: "/old")
        folder.cues = [existing]
        folder.placements = [
            CuePlacement(cueID: existing.id, frame: 10, laneName: "R1"),
            CuePlacement(cueID: existing.id, frame: 100, laneName: "R1")
        ]

        let recorder = Recorder()
        recorder.begin(
            folder: &folder,
            atFrame: 0,
            laneName: "R1",
            mode: .overwrite,
            overwriteRange: 0..<50
        )
        #expect(folder.placements.count == 1)
        #expect(folder.placements.first?.frame == 100)
    }

    @Test("Một phiên REC = một snapshot undo")
    func singleUndoSnapshot() throws {
        var folder = Folder(name: "B")
        let recorder = Recorder()
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)
        for index in 0..<5 {
            _ = recorder.ingest(
                folder: &folder,
                message: OSCMessage(address: "/composition/layers/1/clips/\(index + 1)/connect"),
                frame: index * 10,
                laneName: nil
            )
        }
        let snapshot = try #require(recorder.end())
        #expect(snapshot.placements.isEmpty)
        #expect(folder.placements.count == 5)
    }

    @Test("Cancel khôi phục nguyên trạng")
    func cancelRestores() {
        var folder = Folder(name: "B")
        let recorder = Recorder()
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)
        _ = recorder.ingest(
            folder: &folder,
            message: OSCMessage(address: "/composition/layers/1/clips/1/connect"),
            frame: 1,
            laneName: nil
        )
        recorder.cancel(folder: &folder)
        #expect(folder.placements.isEmpty)
    }

    @Test("Tên cue từ address")
    func cueName() {
        #expect(Recorder.cueName(from: "/composition/layers/1/clips/3/connect") == "L1 C3")
        #expect(Recorder.cueName(from: "/composition/columns/2/connect") == "Column 2")
    }

    @Test("MIDI template")
    func midiTemplate() {
        let recorder = Recorder()
        #expect(recorder.addressForMIDI(note: 60, channel: 1) == "/midi/note/60")
        #expect(recorder.addressForMIDI(note: 62, channel: 2) == "/midi/note/62")
    }
}

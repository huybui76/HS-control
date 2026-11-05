import Testing
import Foundation
@testable import HSControlCore

@Suite("Recorder dedupe/undo semantics")
struct RecorderSemanticsTests {

    @Test("Phiên REC dài tạo đúng MỘT undo snapshot")
    func oneUndoPerSession() throws {
        var folder = Folder(name: "B")
        let history = UndoHistory()
        let recorder = Recorder()

        let before = folder
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)
        for index in 0..<50 {
            _ = recorder.ingest(
                folder: &folder,
                message: OSCMessage(address: "/composition/layers/1/clips/\(index + 1)/connect"),
                frame: index * 3,
                laneName: nil
            )
        }
        let snapshot = try #require(recorder.end())

        // Caller tạo một undo step từ snapshot đầu phiên.
        history.record(before, label: "REC")
        #expect(folder.placements.count == 50)
        #expect(history.depth == 1)
        #expect(snapshot.placements.isEmpty)

        let undone = try #require(history.undo(current: folder))
        #expect(undone.folder.placements.isEmpty)
    }

    @Test("Dedupe không phụ thuộc thứ tự args")
    func dedupeArgsOrder() {
        var folder = Folder(name: "B")
        let recorder = Recorder()
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)

        _ = recorder.ingest(
            folder: &folder,
            message: OSCMessage(address: "/a/connect", args: [.int(1), .int(2)]),
            frame: 10,
            laneName: nil
        )
        // Cùng args, cùng frame -> bỏ.
        _ = recorder.ingest(
            folder: &folder,
            message: OSCMessage(address: "/a/connect", args: [.int(1), .int(2)]),
            frame: 10,
            laneName: nil
        )
        // Khác args -> giữ.
        _ = recorder.ingest(
            folder: &folder,
            message: OSCMessage(address: "/a/connect", args: [.int(2), .int(1)]),
            frame: 10,
            laneName: nil
        )
        #expect(folder.placements.count == 2)
    }

    @Test("Khác frame thì không dedupe")
    func differentFrameNotDeduped() {
        var folder = Folder(name: "B")
        let recorder = Recorder()
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)
        let message = OSCMessage(address: "/a/connect", args: [.int(1)])
        _ = recorder.ingest(folder: &folder, message: message, frame: 10, laneName: nil)
        _ = recorder.ingest(folder: &folder, message: message, frame: 11, laneName: nil)
        #expect(folder.placements.count == 2)
    }

    @Test("Overwrite xoá đúng phạm vi, không đụng ngoài")
    func overwriteRange() {
        var folder = Folder(name: "B")
        let cue = CueDefinition(name: "X", address: "/x/connect")
        folder.cues = [cue]
        folder.placements = [
            CuePlacement(cueID: cue.id, frame: 5, laneName: "R1"),
            CuePlacement(cueID: cue.id, frame: 50, laneName: "R1"),
            CuePlacement(cueID: cue.id, frame: 500, laneName: "R1")
        ]

        let recorder = Recorder()
        recorder.begin(
            folder: &folder,
            atFrame: 40,
            laneName: "R1",
            mode: .overwrite,
            overwriteRange: 40..<200
        )
        #expect(folder.placements.count == 2)
        #expect(folder.placements.map(\.frame).sorted() == [5, 500])
    }

    @Test("Filter regex áp dụng đúng")
    func regexFilter() {
        var folder = Folder(name: "B")
        let recorder = Recorder()
        recorder.filterPreset = .regex
        recorder.filterRegex = "^/show/"
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)

        _ = recorder.ingest(folder: &folder, message: OSCMessage(address: "/show/go"), frame: 1, laneName: nil)
        _ = recorder.ingest(folder: &folder, message: OSCMessage(address: "/other/go"), frame: 2, laneName: nil)
        #expect(folder.placements.count == 1)
    }

    @Test("begin không chạy chồng khi đã có phiên")
    func noDoubleBegin() {
        var folder = Folder(name: "B")
        let recorder = Recorder()
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)
        _ = recorder.ingest(folder: &folder, message: OSCMessage(address: "/a/connect"), frame: 1, laneName: nil)
        // begin lần hai không được reset dedupe của phiên đang mở.
        recorder.begin(folder: &folder, atFrame: 0, laneName: "R1", mode: .overdub)
        _ = recorder.ingest(folder: &folder, message: OSCMessage(address: "/a/connect"), frame: 1, laneName: nil)
        #expect(folder.placements.count == 1)
    }
}

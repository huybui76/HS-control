import Testing
import Foundation
@testable import HSControlCore

/// Kiểm tra hiệu năng đường nóng với 5000 cue — đúng mục tiêu vận hành live show.
@Suite("Timeline performance", .serialized)
struct TimelinePerformanceTests {

    private func makeFolder(cueCount: Int) -> Folder {
        var folder = Folder(name: "Big")
        var cues: [CueDefinition] = []
        var placements: [CuePlacement] = []
        cues.reserveCapacity(cueCount)
        placements.reserveCapacity(cueCount)
        for index in 0..<cueCount {
            let definition = CueDefinition(
                name: "Cue \(index)",
                address: "/composition/layers/1/clips/\(index % 100 + 1)/connect",
                args: [.int(1)]
            )
            cues.append(definition)
            placements.append(CuePlacement(
                cueID: definition.id,
                frame: index * 3,
                laneName: index % 2 == 0 ? "R1" : "R2"
            ))
        }
        folder.cues = cues
        folder.placements = placements
        return folder
    }

    @Test("flattenedCues 5000 cue dưới 100 ms")
    func flattenFiveThousand() {
        let folder = makeFolder(cueCount: 5000)
        let start = Date()
        let flat = folder.flattenedCues()
        let elapsed = Date().timeIntervalSince(start)

        #expect(flat.count == 5000)
        #expect(flat[0].placement.frame <= flat[4999].placement.frame)
        #expect(elapsed < 0.1, "flattenedCues mất \(elapsed)s")
    }

    @Test("1000 tick scheduler với 5000 cue dưới 1 giây")
    func schedulerTicks() {
        let folder = makeFolder(cueCount: 5000)
        let cues = folder.flattenedCues()
        var scheduler = CueScheduler()
        scheduler.seek(to: 0, cues: cues)

        let start = Date()
        // 1000 tick, mỗi tick tiến 5 frame — mô phỏng engine 10 ms nhưng nén thời gian.
        for tick in 0..<1000 {
            _ = scheduler.dueCues(cues, at: Double(tick * 5))
        }
        let elapsed = Date().timeIntervalSince(start)
        #expect(elapsed < 1.0, "1000 tick mất \(elapsed)s")
    }

    @Test("Seek 500 lần qua 5000 cue dùng binary search")
    func seekPerformance() {
        let cues = makeFolder(cueCount: 5000).flattenedCues()
        var scheduler = CueScheduler()
        let start = Date()
        for index in 0..<500 {
            scheduler.seek(to: Double(index * 29), cues: cues)
        }
        let elapsed = Date().timeIntervalSince(start)
        #expect(elapsed < 0.5, "500 seek mất \(elapsed)s")
    }

    @Test("Snapshot cache không dựng lại mỗi tick")
    func snapshotCacheReuse() throws {
        let engine = PlaybackEngine()
        engine.configure(songURL: { _ in nil }, oscDispatch: { _ in })
        let folder = makeFolder(cueCount: 5000)
        engine.setProject(Project(songs: [folder], activeSongID: folder.id))

        let first = try #require(engine.currentFolderSnapshot())
        let start = Date()
        for _ in 0..<1000 {
            _ = engine.currentFolderSnapshot()
        }
        let elapsed = Date().timeIntervalSince(start)
        #expect(elapsed < 0.5, "1000 lần đọc cache mất \(elapsed)s")
        #expect(first.cues.count == 5000)
    }

    @Test("OSCRing giữ giới hạn cứng, không tăng bộ nhớ")
    func ringCap() {
        let ring = OSCRing(capacity: 1024)
        for index in 0..<100_000 {
            _ = ring.push(
                address: "/addr/\(index % 50)",
                value: Float(index),
                timestampNanos: UInt64(index)
            )
        }
        #expect(ring.storedCount == 1024)
        #expect(ring.overflowed == 98_976)
    }

    @Test("OSCMonitor có CAP cứng")
    func monitorCap() {
        let monitor = OSCMonitor(maxRows: 300)
        monitor.setEnabled(true)
        for index in 0..<10_000 {
            monitor.recordIncoming(
                OSCMessage(address: "/a/\(index)", args: [.int(Int32(index))]),
                source: "test",
                timestampNanos: UInt64(index)
            )
        }
        let snapshot = monitor.snapshot()
        #expect(snapshot.count == 300)
        #expect(monitor.currentStats().received == 10_000)
        #expect(monitor.currentStats().dropped == 9_700)
    }
}

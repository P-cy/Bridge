import XCTest
@testable import BridgeCore

final class MemoryBreakdownTests: XCTestCase {
    func testReadsTheLargePartsAndSkipsTheRest() {
        let parts = MemoryBreakdown.parse("""
        Palworld [1]: 64-bit    Footprint: 8935 MB (16384 bytes per page)
          Dirty      Clean  Reclaimable    Regions    Category
            ---        ---          ---        ---    ---
        3775 MB        0 B      2400 KB         18    (unmapped) (graphics)
           2 GB        0 B          0 B       7018    WINE_RESERVE
        7792 KB        0 B          0 B        624    untagged (VM_ALLOCATE)
        8935 MB      66 MB        21 MB      30871    TOTAL
        """)
        XCTAssertEqual(parts.map(\.name), ["(unmapped) (graphics)", "WINE_RESERVE"])
        XCTAssertEqual(parts.map(\.megabytes), [3775, 2048])
    }

    func testReadsARealProcess() throws {
        var block = [UInt8](repeating: 1, count: 200 << 20)
        for page in stride(from: 0, to: block.count, by: 4096) { block[page] = UInt8(truncatingIfNeeded: page >> 12) }
        let summary = MemoryBreakdown.summary(pid: ProcessInfo.processInfo.processIdentifier)
        XCTAssertTrue(summary.contains("MALLOC"), summary)
        XCTAssertGreaterThan(block.count, 0)
    }

    func testLogIsKeptBetweenSessionsUntilItIsLarge() throws {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: log) }
        XCTAssertTrue(MemoryBreakdown.shouldStartAgain(log: log))
        try Data("line\n".utf8).write(to: log)
        XCTAssertFalse(MemoryBreakdown.shouldStartAgain(log: log))
        try Data(count: MemoryBreakdown.largestLog + 1).write(to: log)
        XCTAssertTrue(MemoryBreakdown.shouldStartAgain(log: log))
    }
}

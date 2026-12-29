@testable import BridgeCore
import XCTest

final class MemoryGuardTests: XCTestCase {
    private func gb(_ n: Double) -> UInt64 { UInt64(n * 1_073_741_824) }

    func testWarnsOnceWhenAGameKeepsGrowing() {
        var memory = MemoryGuard(physicalMemory: gb(16))
        XCTAssertFalse(memory.shouldWarn(footprint: gb(12.5), playedFor: 60), "still loading")
        XCTAssertFalse(memory.shouldWarn(footprint: gb(8), playedFor: 200))
        XCTAssertFalse(memory.shouldWarn(footprint: gb(11.9), playedFor: 900))
        XCTAssertTrue(memory.shouldWarn(footprint: gb(12.1), playedFor: 930))
        XCTAssertFalse(memory.shouldWarn(footprint: gb(12.4), playedFor: 960))
        XCTAssertFalse(memory.shouldWarn(footprint: gb(14), playedFor: 990))
        XCTAssertTrue(memory.shouldWarn(footprint: gb(14.2), playedFor: 1020))
    }

    func testLeavesAGameAloneThatIsLargeFromTheStart() {
        var memory = MemoryGuard(physicalMemory: gb(8))
        XCTAssertFalse(memory.shouldWarn(footprint: gb(7.5), playedFor: 200))
        XCTAssertFalse(memory.shouldWarn(footprint: gb(8.5), playedFor: 900))
        XCTAssertTrue(memory.shouldWarn(footprint: gb(9.1), playedFor: 1800))
    }

    func testIgnoresAMissingReading() {
        var memory = MemoryGuard(physicalMemory: gb(16))
        XCTAssertFalse(memory.shouldWarn(footprint: 0, playedFor: 900))
        XCTAssertFalse(memory.shouldWarn(footprint: gb(12.5), playedFor: 930), "first real reading sets the start")
    }
}

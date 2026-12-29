@testable import BridgeCore
import XCTest

final class SteamExitTests: XCTestCase {
    func testReadsHowTheLastGameEnded() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let bottle = Bottle(name: "b", url: root, config: BottleConfig())
        XCTAssertFalse(Steam.lastGameClosedNormally(in: bottle))
        let logs = bottle.driveC.appendingPathComponent("Program Files (x86)/Steam/logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let log = logs.appendingPathComponent("gameprocess_log.txt")
        let crash = "[t] AppID 1 no longer tracking PID 2, exit code 3\r\n", fine = "[t] AppID 1 no longer tracking PID 4, exit code 0\r\n"
        try (crash + fine + "[t] Remove 1 from running list\r\n").write(to: log, atomically: true, encoding: .utf8)
        XCTAssertTrue(Steam.lastGameClosedNormally(in: bottle))
        try (fine + crash).write(to: log, atomically: true, encoding: .utf8)
        XCTAssertFalse(Steam.lastGameClosedNormally(in: bottle))
    }
}

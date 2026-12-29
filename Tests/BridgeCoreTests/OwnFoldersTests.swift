@testable import BridgeCore
import XCTest

final class OwnFoldersTests: XCTestCase {
    func testLinksToTheMacBecomeFoldersInTheBottle() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let mac = root.appendingPathComponent("mac/Documents")
        let user = root.appendingPathComponent("bottle/drive_c/users/player")
        try fm.createDirectory(at: mac, withIntermediateDirectories: true)
        try fm.createDirectory(at: user.appendingPathComponent("Desktop"), withIntermediateDirectories: true)
        let mine = mac.appendingPathComponent("mine.txt")
        try "keep".write(to: mine, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: user.appendingPathComponent("Documents"), withDestinationURL: mac)

        let bottle = Bottle(name: "bottle", url: root.appendingPathComponent("bottle"), config: BottleConfig())
        try bottle.keepFoldersInside()

        let documents = user.appendingPathComponent("Documents").path
        XCTAssertNil(try? fm.destinationOfSymbolicLink(atPath: documents))
        XCTAssertFalse(fm.fileExists(atPath: documents + "/mine.txt"))
        XCTAssertEqual(try String(contentsOf: mine, encoding: .utf8), "keep")
    }
}

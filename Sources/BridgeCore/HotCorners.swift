import Foundation

/// Pauses macOS hot corners while a game runs, and puts them back after it.
///
/// Turning the camera pushes the pointer into the screen's corners. If a corner
/// starts the screen saver or shows the desktop, the game disappears. The
/// original values are written to disk before anything changes, so they come
/// back even if Bridge or the Mac stops in the middle.
public struct HotCorners {
    static let domain = "com.apple.dock" as CFString
    static let corners = ["wvous-tl-corner", "wvous-tr-corner", "wvous-bl-corner", "wvous-br-corner"]
    /// The Dock's value for a corner that does nothing.
    static let nothing = 1

    let saveFile: URL
    let read: (String) -> Int?
    let write: ([String: Int]) -> Void

    public init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.init(
            saveFile: support.appendingPathComponent("Bridge/hot-corners.json"),
            read: { CFPreferencesCopyAppValue($0 as CFString, Self.domain) as? Int },
            write: { values in
                for (key, value) in values {
                    CFPreferencesSetAppValue(key as CFString, value as CFNumber, Self.domain)
                }
                CFPreferencesAppSynchronize(Self.domain)
                // The Dock reads these only when it starts. macOS restarts it at once.
                let dock = Process()
                dock.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
                dock.arguments = ["Dock"]
                dock.standardError = FileHandle.nullDevice
                if (try? dock.run()) != nil { dock.waitUntilExit() }
            })
    }

    init(saveFile: URL, read: @escaping (String) -> Int?, write: @escaping ([String: Int]) -> Void) {
        self.saveFile = saveFile
        self.read = read
        self.write = write
    }

    /// The corners that do something. 0 and 1 both mean "nothing".
    var active: [String: Int] {
        var found: [String: Int] = [:]
        for key in Self.corners {
            if let value = read(key), value > Self.nothing { found[key] = value }
        }
        return found
    }

    /// Whether the player has a corner that could interrupt a game.
    public var isInUse: Bool { !active.isEmpty || isPaused }

    public var isPaused: Bool { FileManager.default.fileExists(atPath: saveFile.path) }

    /// Does nothing if no corner is set, or if the originals cannot be saved first.
    public func pause() {
        guard !isPaused else { return }
        let originals = active
        guard !originals.isEmpty, let data = try? JSONEncoder().encode(originals) else { return }
        try? FileManager.default.createDirectory(
            at: saveFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? data.write(to: saveFile, options: .atomic)) != nil else { return }
        write(originals.mapValues { _ in Self.nothing })
    }

    public func restore() {
        guard let data = try? Data(contentsOf: saveFile) else { return }
        if let originals = try? JSONDecoder().decode([String: Int].self, from: data) {
            // Leave a corner alone if the player has set it again since.
            let untouched = originals.filter { (read($0.key) ?? Self.nothing) <= Self.nothing }
            if !untouched.isEmpty { write(untouched) }
        }
        try? FileManager.default.removeItem(at: saveFile)
    }

    /// Runs `body` with the corners paused if `enabled`.
    public func paused<T>(if enabled: Bool, during body: () throws -> T) rethrows -> T {
        if enabled { pause() }
        defer { if enabled { restore() } }
        return try body()
    }
}

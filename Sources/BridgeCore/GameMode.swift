import Foundation

/// Manages per-game `.app` launcher bundles so macOS activates Game Mode for
/// Windows games running under a Wine engine that includes the `WINE_GAME_MODE`
/// loader hook (such as Bridge's `core` or `tuned` engine lines).
///
/// Important: the bundle is ad-hoc signed WITHOUT hardened runtime
/// (`--options runtime`). Hardened runtime blocks loading Bridge's unsigned
/// `ntdll.so` and strips `DYLD_*` variables.
public struct GameModeBundle {
    public let engine: Engine
    /// Exact Windows executable filename that owns the game window,
    /// e.g. `Palworld-Win64-Shipping.exe`.
    public let executable: String
    let fileManager: FileManager

    public enum GameModeError: Error, CustomStringConvertible {
        case invalidExecutable(String)
        case engineUnsupported(URL)
        case missingLoader(URL)
        case commandFailed(String, Int32)

        public var description: String {
            switch self {
            case .invalidExecutable(let name):
                return "Invalid executable name '\(name)'. Pass a filename like 'Game.exe', not a path."
            case .engineUnsupported(let root):
                return "Engine at \(root.path) does not include the WINE_GAME_MODE exec hook. Switch the bottle to the 'core' or 'tuned' engine first."
            case .missingLoader(let url):
                return "Wine loader binary not found at \(url.path)."
            case .commandFailed(let cmd, let status):
                return "\(cmd) failed with status \(status)."
            }
        }
    }

    public init(engine: Engine, executable: String, fileManager: FileManager = .default) {
        self.engine = engine
        self.executable = executable
        self.fileManager = fileManager
    }

    /// Stem without `.exe` extension, used for the bundle name.
    public var appName: String {
        let trimmed = executable.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasSuffix(".exe") {
            return String(trimmed.dropLast(4))
        }
        return trimmed
    }

    /// Safe lowercase bundle identifier component.
    public var bundleSlug: String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        let cleaned = appName.lowercased().unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return collapsed.isEmpty ? "game" : collapsed
    }

    /// Root folder inside the engine where `WINE_GAME_MODE` looks for `<Name>.app`.
    public var gameModeDirectory: URL {
        engine.root.appendingPathComponent("lib/wine/game-mode", isDirectory: true)
    }

    /// Bundle URL, e.g. `<engine>/lib/wine/game-mode/Palworld-Win64-Shipping.app`.
    public var url: URL {
        gameModeDirectory.appendingPathComponent("\(appName).app", isDirectory: true)
    }

    /// Original Wine unix loader binary copied into the bundle.
    public var sourceLoader: URL {
        let unixLoader = engine.root.appendingPathComponent("lib/wine/x86_64-unix/wine")
        if fileManager.isExecutableFile(atPath: unixLoader.path) { return unixLoader }
        let binLoader = engine.root.appendingPathComponent("bin/wine")
        return binLoader
    }

    /// Loader binary inside the generated bundle.
    public var bundledLoader: URL {
        url.appendingPathComponent("Contents/MacOS/wine")
    }

    /// Whether the bundle exists, has its Info.plist, and matches the engine loader's size.
    public var isInstalled: Bool {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        guard fileManager.isExecutableFile(atPath: bundledLoader.path),
              fileManager.fileExists(atPath: plist.path)
        else { return false }
        return true
    }

    public static func isValidExecutableName(_ name: String) -> Bool {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.hasPrefix(".") else { return false }
        return true
    }

    /// Builds `Contents/Info.plist` dictionary declaring macOS Game Mode support.
    public func infoPlistDictionary() -> [String: Any] {
        [
            "CFBundleDevelopmentRegion": "en",
            "CFBundleExecutable": "wine",
            "CFBundleIdentifier": "local.bridge.game.\(bundleSlug)",
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleName": appName,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
            "LSApplicationCategoryType": "public.app-category.action-games",
            "LSSupportsGameMode": true,
            "NSHighResolutionCapable": true,
        ]
    }

    /// Creates (or recreates) and ad-hoc signs the Game Mode `.app` bundle inside the engine.
    @discardableResult
    public func install(requireHook: Bool = true) throws -> URL {
        guard Self.isValidExecutableName(executable) else {
            throw GameModeError.invalidExecutable(executable)
        }
        if engine.isARM64Native {
            throw GameModeError.engineUnsupported(engine.root)
        }
        if requireHook, !engine.supportsGameModeExec {
            throw GameModeError.engineUnsupported(engine.root)
        }
        let loader = sourceLoader
        guard fileManager.isExecutableFile(atPath: loader.path) else {
            throw GameModeError.missingLoader(loader)
        }

        try fileManager.createDirectory(at: gameModeDirectory, withIntermediateDirectories: true)
        let staging = gameModeDirectory.appendingPathComponent(".stage-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }

        let stagedApp = staging.appendingPathComponent("\(appName).app", isDirectory: true)
        let contents = stagedApp.appendingPathComponent("Contents", isDirectory: true)
        let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
        try fileManager.createDirectory(at: macOS, withIntermediateDirectories: true)

        let stagedLoader = macOS.appendingPathComponent("wine")
        try fileManager.copyItem(at: loader, to: stagedLoader)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stagedLoader.path)

        let plistData = try PropertyListSerialization.data(
            fromPropertyList: infoPlistDictionary(), format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"), options: .atomic)

        // Ad-hoc sign WITHOUT `--options runtime` so unsigned ntdll.so and DYLD_* remain allowed.
        try Self.run("/usr/bin/codesign", ["--force", "--sign", "-", stagedApp.path])
        try Self.run("/usr/bin/codesign", ["--verify", "--strict", stagedApp.path])

        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
        try fileManager.moveItem(at: stagedApp, to: url)
        return url
    }

    public func remove() throws {
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
    }

    /// Queries macOS Game Mode status via `xcrun gamepolicyctl game-mode status` if Xcode tools exist.
    public static func systemStatus() -> String? {
        // Without Apple's developer tools, xcrun opens a window offering to install them.
        guard (try? run("/usr/bin/xcode-select", ["-p"])) != nil else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["gamepolicyctl", "game-mode", "status"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                // Drop terminal colours, which end up as junk in a pasted report.
                .replacingOccurrences(of: "\u{1B}?\\[[0-9;]*m", with: "", options: .regularExpression)
            return text.isEmpty ? nil : text
        } catch {
            return nil
        }
    }

    private static func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw GameModeError.commandFailed(
                URL(fileURLWithPath: executable).lastPathComponent, process.terminationStatus)
        }
    }
}

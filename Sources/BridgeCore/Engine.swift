import Foundation

/// A Wine installation that runs Windows programs.
public struct Engine: Equatable {
    /// Root that contains `bin/wine`, `lib/`, `share/`.
    public let root: URL

    /// The loader binary. Wine 8+ ships `wine`; older builds such as the
    /// Game Porting Toolkit's only ship `wine64`.
    public var wine: URL {
        let modern = root.appendingPathComponent("bin/wine")
        if FileManager.default.isExecutableFile(atPath: modern.path) { return modern }
        let legacy = root.appendingPathComponent("bin/wine64")
        return FileManager.default.isExecutableFile(atPath: legacy.path) ? legacy : modern
    }
    public var wineserver: URL { root.appendingPathComponent("bin/wineserver") }

    /// Apple's D3DMetal support library, present only in engines that carry D3DMetal.
    public var d3dShared: URL { root.appendingPathComponent("lib/external/libd3dshared.dylib") }

    /// Whether this engine is a native ARM64 Wine build (e.g. Mach9 + FEX)
    /// rather than an x86_64 Wine build running under Rosetta 2.
    public var isARM64Native: Bool {
        FileManager.default.fileExists(
            atPath: root.appendingPathComponent("lib/wine/aarch64-unix/ntdll.so").path)
    }

    private var unixLibDirectory: URL {
        root.appendingPathComponent(isARM64Native ? "lib/wine/aarch64-unix" : "lib/wine/x86_64-unix")
    }

    private var windowsLibDirectory: URL {
        root.appendingPathComponent(isARM64Native ? "lib/wine/aarch64-windows" : "lib/wine/x86_64-windows")
    }

    private func unixLibrary(_ filename: String, contains marker: String) -> Bool {
        let file = unixLibDirectory.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
        return data.range(of: Data(marker.utf8)) != nil
    }

    /// Whether this Wine build has MSync, a faster way to wait on Windows
    /// events and mutexes that only CrossOver-derived builds include.
    public var supportsMSync: Bool {
        unixLibrary("ntdll.so", contains: "WINEMSYNC")
    }

    /// Whether this Wine build includes the `WINE_GAME_MODE` exec hook that
    /// re-execs matching Windows games through a Game Mode `.app` bundle.
    public var supportsGameModeExec: Bool {
        !isARM64Native && unixLibrary("ntdll.so", contains: "WINE_GAME_MODE")
    }

    /// Whether `winemac.so` carries Bridge's `WINEMAC_DIRECT_SCANOUT` layer-clearing patch.
    public var supportsDirectScanout: Bool {
        unixLibrary("winemac.so", contains: "WINEMAC_DIRECT_SCANOUT")
    }

    /// Whether `winemac.so` carries Recall's `WINEMAC_MOUSELOOK` raw-input patch.
    public var supportsMouselook: Bool {
        unixLibrary("winemac.so", contains: "WINEMAC_MOUSELOOK")
    }

    /// Whether this engine ships NGX libraries needed for DLSS-to-MetalFX.
    public var hasMetalFXLibraries: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: windowsLibDirectory.appendingPathComponent("nvngx.dll").path)
            || fm.fileExists(atPath: windowsLibDirectory.appendingPathComponent("nvngx-on-metalfx.dll").path)
    }

    public init(root: URL) {
        self.root = root
    }

    public enum LocateError: Error, CustomStringConvertible {
        case notFound([String])

        public var description: String {
            switch self {
            case .notFound(let tried):
                return "No Wine engine found. Tried:\n" + tried.map { "  \($0)" }.joined(separator: "\n")
                    + "\nSet BRIDGE_WINE_ROOT to a folder containing bin/wine."
            }
        }
    }

    static let defaultRoots = [
        "/Applications/Wine Stable.app/Contents/Resources/wine",
        "/Applications/Wine Staging.app/Contents/Resources/wine",
        "/Applications/Wine Devel.app/Contents/Resources/wine",
    ]

    /// Finds an engine: `BRIDGE_WINE_ROOT` first, then Bridge-managed engines,
    /// then standalone Wine.app bundles. Never treats `/opt/homebrew` or `/usr/local`
    /// as a cloneable Wine root.
    public static func locate(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) throws -> Engine {
        var candidates: [String] = []
        if let override = environment["BRIDGE_WINE_ROOT"], !override.isEmpty {
            candidates.append(override)
        }
        // A Wine built from CrossOver's published source is preferred when
        // present: it has MSync and what DXMT and D3DMetal need.
        let installer = GraphicsInstaller.default(environment: environment)
        candidates.append(installer.crossOverEngineURL.path)
        candidates.append(installer.directEngineURL.path)
        candidates.append(installer.coreEngineURL.path)
        candidates.append(installer.upstreamWineEngineURL.path)
        candidates += defaultRoots
        for path in candidates {
            let engine = Engine(root: URL(fileURLWithPath: path))
            if fileManager.isExecutableFile(atPath: engine.wine.path) {
                return engine
            }
        }
        throw LocateError.notFound(candidates)
    }

    /// Output of `wine --version`, e.g. `wine-11.0`.
    public func version() throws -> String {
        let process = Process()
        process.executableURL = wine
        process.arguments = ["--version"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

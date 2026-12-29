import CryptoKit
import Foundation

/// A downloadable archive pinned to an exact checksum.
struct PinnedDownload {
    let url: URL
    let sha256: String
    /// Size of the file, for showing progress. 0 when not worth showing.
    var bytes: Int64 = 0
}

/// Installs graphics translation layers.
///
/// DXMT ships as Wine "builtin" DLLs. Wine 11 always prefers the builtins in
/// its own `lib/wine` folder over `WINEDLLPATH` or the bottle's system32
/// (checked by experiment), so DXMT cannot be added per bottle. Instead we keep
/// a copy-on-write clone of the engine with DXMT added, and bottles that use
/// DXMT run on that clone.
public struct GraphicsInstaller {
    static let dxmtVersion = "v0.81"
    static let dxmt = PinnedDownload(
        url: URL(string: "https://github.com/3Shain/dxmt/releases/download/v0.81/dxmt-v0.81.tar.gz")!,
        sha256: "476e59eccd974c3dc74510ea8a9d8d923684414ff1a67c3c76d919cc05eccbe3")

    /// Gcenx's packaging of Apple's Game Porting Toolkit 3.0: Wine 7.7 with
    /// Apple's patches, D3DMetal and MSync. Apple licenses D3DMetal for
    /// personal evaluation, not for redistribution in a product, so it is
    /// downloaded on the user's machine on request and never shipped with Bridge.
    static let gptkVersion = "3.0-3"
    static let gptk = PinnedDownload(
        url: URL(string: "https://github.com/Gcenx/game-porting-toolkit/releases/download/Game-Porting-Toolkit-3.0-3/game-porting-toolkit-3.0-3.tar.xz")!,
        sha256: "d377683937340f914823dbb2e1252b329cbf834ff58907d0293db8cebf0e392e",
        bytes: 239_200_808)

    /// DXVK for macOS: Direct3D 10/11 on Vulkan, which MoltenVK turns into Metal.
    /// Unlike DXMT it needs nothing special from Wine, so it works on a plain
    /// Wine build. Its DLLs are ordinary Windows DLLs copied into the bottle.
    static let dxvkVersion = "v1.10.3-20230507-repack"
    static let dxvk = PinnedDownload(
        url: URL(string: "https://github.com/Gcenx/DXVK-macOS/releases/download/v1.10.3-20230507-repack/dxvk-macOS-async-v1.10.3-20230507-repack.tar.gz")!,
        sha256: "acd1520ad105d8ef124a09c8e11a259a5dc8bdc565ad18e0e52693f9807b2477")
    static let dxvkLibraries = ["d3d10core.dll", "d3d11.dll"]

    /// Signed, notarized native ARM64 Wine + FEX build for macOS 26 (Mach9 0.4.0,
    /// built-in ARM64 DXMT; frozen at Wine 11.21 as last macOS 26 release).
    /// Do NOT overlay x86 DLLs onto this engine; doing so breaks the bundle seal.
    static let arm64EngineName = "mach9-0.4.0"
    static let mach9 = PinnedDownload(
        url: URL(string: "https://github.com/athei/mach9/releases/download/v0.4.0/wine-v0.4.0-macos-arm64.tar.xz")!,
        sha256: "3b81aac9b93d5652872673b400769ec525f3bc2f1f7e2ec82c9f851d0a0db05d")

    /// Folder holding engine clones, e.g. `~/Library/Application Support/Bridge/Engines`.
    public let enginesRoot: URL
    let fileManager: FileManager

    public enum InstallError: Error, CustomStringConvertible {
        case unsupported(GraphicsBackend)
        case checksumMismatch(expected: String, actual: String)
        case commandFailed(String, Int32)
        case downloadFailed(Int32)
        case notEnoughDiskSpace(neededGB: Int)
        case inUse(String)
        case notInstalled(GraphicsBackend)
        case notBuilt(String)
        case metalFXUnsupported(String)

        public var description: String {
            switch self {
            case .unsupported(let backend):
                return "Graphics backend '\(backend.rawValue)' is not supported yet. Use wined3d, dxmt or d3dmetal."
            case .checksumMismatch(let expected, let actual):
                return "Download is corrupt or was tampered with (sha256 \(actual), expected \(expected))."
            case .commandFailed(let command, let status):
                return "\(command) failed with status \(status)."
            case .downloadFailed(let status):
                return "The download failed (curl status \(status)). Check your internet connection and try again."
            case .notEnoughDiskSpace(let gb):
                return "Not enough free disk space. Setup needs about \(gb) GB."
            case .inUse(let bottle):
                return "Steam or a game is still running in '\(bottle)'. Quit it first."
            case .notInstalled(let backend):
                return "The engine for '\(backend.rawValue)' is not installed. Create the bottle with: bridge bottle create <name> --graphics \(backend.rawValue)"
            case .notBuilt(let name):
                return "'\(name)' has not been built on this Mac. It is not downloaded: see docs/building-the-engine.md."
            case .metalFXUnsupported(let reason):
                return "MetalFX (DLSS translation) cannot be enabled: \(reason)"
            }
        }
    }

    public init(enginesRoot: URL, fileManager: FileManager = .default) {
        self.enginesRoot = enginesRoot
        self.fileManager = fileManager
    }

    public static func `default`(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> GraphicsInstaller {
        if let override = environment["BRIDGE_ENGINES"], !override.isEmpty {
            return GraphicsInstaller(enginesRoot: URL(fileURLWithPath: override))
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return GraphicsInstaller(enginesRoot: support.appendingPathComponent("Bridge/Engines"))
    }

    /// The engine a bottle using DXMT on `base` runs on.
    func dxmtEngineURL(base: Engine) throws -> URL {
        let layer = isTunedBuild(base) ? Self.tunedDXMTName : "dxmt-\(Self.dxmtVersion)"
        return enginesRoot.appendingPathComponent("\(try cloneName(of: base))-\(layer)", isDirectory: true)
    }

    /// Wine 11 built from CrossOver's published (LGPL) source. Setup downloads it.
    static let crossOverEngineName = "cxwine-11.0"
    public var crossOverEngineURL: URL {
        enginesRoot.appendingPathComponent(Self.crossOverEngineName, isDirectory: true)
    }

    /// A plain upstream Wine 11.0, if the player has put one here. Kept apart
    /// from `cxwine-11.0` because D3DMetal does not work on it.
    static let upstreamWineEngineName = "wine-11.0"
    public var upstreamWineEngineURL: URL {
        enginesRoot.appendingPathComponent(Self.upstreamWineEngineName, isDirectory: true)
    }

    /// Wine 11 built locally from CrossOver's source with the three universal
    /// zero-pause patches (forked registry saves, lock-free Unix library loads
    /// + msync fd fix + WINE_GAME_MODE exec hook, win32u font-handle fix).
    /// Compatible with stock DXMT and D3DMetal 3.0.
    static let coreEngineName = "cxwine-11.0-core-1"
    public var coreEngineURL: URL {
        enginesRoot.appendingPathComponent(Self.coreEngineName, isDirectory: true)
    }

    /// `core` plus Recall's activation/click-stall fix, raw mouselook, audio
    /// hot-swap, and Bridge's surgical `WINEMAC_DIRECT_SCANOUT` patch.
    static let directEngineName = "cxwine-11.0-direct-1"
    public var directEngineURL: URL {
        enginesRoot.appendingPathComponent(Self.directEngineName, isDirectory: true)
    }

    /// Experimental native ARM64 Wine + FEX engine (Mach9 0.4.0).
    public var arm64EngineURL: URL {
        enginesRoot.appendingPathComponent(Self.arm64EngineName, isDirectory: true)
    }

    /// The same source with the fixes listed in docs/building-the-engine.md
    /// applied, built on this Mac. Bottles on the tuned line run on it.
    static let tunedEngineName = "cxwine-11.0-recall-1.6.7"
    public var tunedEngineURL: URL {
        enginesRoot.appendingPathComponent(Self.tunedEngineName, isDirectory: true)
    }

    /// DXMT built from the fork and patches that go with the tuned engine.
    /// It draws through functions that only the tuned engine's Mac driver
    /// exports, so it is never put on another engine.
    static let tunedDXMTName = "dxmt-recall-1.6.7"
    public var tunedDXMTURL: URL {
        enginesRoot.appendingPathComponent(Self.tunedDXMTName, isDirectory: true)
    }

    public func isCoreBuild(_ base: Engine) -> Bool {
        base.root.standardizedFileURL == coreEngineURL.standardizedFileURL
    }

    public func isDirectBuild(_ base: Engine) -> Bool {
        base.root.standardizedFileURL == directEngineURL.standardizedFileURL
    }

    public func isARM64Build(_ base: Engine) -> Bool {
        base.root.standardizedFileURL == arm64EngineURL.standardizedFileURL || base.isARM64Native
    }

    public func isTunedBuild(_ base: Engine) -> Bool {
        base.root.standardizedFileURL == tunedEngineURL.standardizedFileURL
    }

    /// Whether `base` is built from CrossOver's source, the only kind of
    /// x86_64 Wine 11 that D3DMetal 3.0 and DXMT can draw with.
    public func isCrossOverBuild(_ base: Engine) -> Bool {
        base.root.standardizedFileURL == crossOverEngineURL.standardizedFileURL
            || isCoreBuild(base)
            || isDirectBuild(base)
            || isTunedBuild(base)
    }

    /// Validates that MetalFX (DLSS translation) is supported for this bottle
    /// configuration and macOS version.
    public static func validateMetalFX(
        for config: BottleConfig,
        macOSMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) throws {
        if config.engine == .arm64 {
            throw InstallError.metalFXUnsupported(
                "MetalFX on the experimental arm64+FEX engine is untested and disabled for safety.")
        }
        switch config.graphics {
        case .wined3d, .dxvk:
            throw InstallError.metalFXUnsupported(
                "\(config.graphics.rawValue) has no DLSS-to-MetalFX translation. Switch to dxmt or d3dmetal.")
        case .dxmt:
            if config.engine == .tuned {
                throw InstallError.metalFXUnsupported(
                    "the tuned DXMT build omits nvapi64.dll and nvngx.dll. Use the standard, core, or direct engine.")
            }
        case .d3dmetal:
            if macOSMajorVersion < 26 {
                throw InstallError.metalFXUnsupported(
                    "D3DMetal 3.0 MetalFX upscaling requires macOS 26 or later (found macOS \(macOSMajorVersion)).")
            }
        }
    }

    /// Downloads Mach9 0.4.0 (signed/notarized native ARM64 Wine + FEX) if missing.
    @discardableResult
    public func installARM64Base() throws -> Engine {
        if fileManager.isExecutableFile(atPath: Engine(root: arm64EngineURL).wine.path) {
            return Engine(root: arm64EngineURL)
        }
        try fileManager.createDirectory(at: enginesRoot, withIntermediateDirectories: true)
        let work = try makeWorkDirectory()
        defer { try? fileManager.removeItem(at: work) }
        let archive = work.appendingPathComponent("mach9.tar.xz")
        try Self.download(Self.mach9, to: archive)
        try Self.run("/usr/bin/tar", ["-xf", archive.path, "-C", work.path])
        // Locate extracted root containing bin/wine.
        let rootCandidate: URL? = fileManager.enumerator(at: work, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .first { $0.lastPathComponent == "wine" && $0.deletingLastPathComponent().lastPathComponent == "bin" }?
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        guard let extractedRoot = rootCandidate else {
            throw InstallError.notBuilt(Self.arm64EngineName)
        }
        try fileManager.moveItem(at: extractedRoot, to: arm64EngineURL)
        return Engine(root: arm64EngineURL)
    }

    /// Ensures `system32/nvngx.dll` is populated inside the bottle before a
    /// MetalFX-enabled game launches.
    public func ensureNGXInstalled(in bottle: Bottle, engine: Engine) throws {
        let ngx = bottle.driveC.appendingPathComponent("windows/system32/nvngx.dll")
        guard !fileManager.fileExists(atPath: ngx.path) else { return }
        _ = try WineRunner(engine: engine, bottle: bottle)
            .run(["wineboot", "--update"], logFile: bottle.logs.appendingPathComponent("wineboot.log"))
    }

    /// The Wine a bottle on `line` starts from, before a graphics layer is added.
    public func baseEngine(
        for line: EngineLine,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> Engine {
        switch line {
        case .standard:
            return try Engine.locate(environment: environment, fileManager: fileManager)
        case .core:
            let engine = Engine(root: coreEngineURL)
            guard fileManager.isExecutableFile(atPath: engine.wine.path) else {
                throw InstallError.notBuilt(Self.coreEngineName)
            }
            return engine
        case .direct:
            let engine = Engine(root: directEngineURL)
            guard fileManager.isExecutableFile(atPath: engine.wine.path) else {
                throw InstallError.notBuilt(Self.directEngineName)
            }
            return engine
        case .tuned:
            let engine = Engine(root: tunedEngineURL)
            guard fileManager.isExecutableFile(atPath: engine.wine.path) else {
                throw InstallError.notBuilt(Self.tunedEngineName)
            }
            return engine
        case .arm64:
            let engine = Engine(root: arm64EngineURL)
            guard fileManager.isExecutableFile(atPath: engine.wine.path) else {
                throw InstallError.notBuilt(Self.arm64EngineName)
            }
            return engine
        }
    }

    /// Name used for clones of `base`, so clones of different builds of the
    /// same Wine version do not collide.
    func cloneName(of base: Engine) throws -> String {
        isCrossOverBuild(base) ? base.root.lastPathComponent : try base.version()
    }

    /// The engine a bottle using D3DMetal on a CrossOver-source `base` runs on.
    func d3dMetalEngineURL(base: Engine) -> URL {
        enginesRoot.appendingPathComponent(
            "\(base.root.lastPathComponent)-d3dmetal-\(Self.gptkVersion)", isDirectory: true)
    }

    /// The Wine family a bottle using `backend` on `base` belongs to. A bottle
    /// can only switch between backends of the same family.
    public func family(of backend: GraphicsBackend, base: Engine) -> String {
        if isARM64Build(base) { return "arm64" }
        return backend == .d3dmetal && !isCrossOverBuild(base) ? "gptk" : "wine"
    }

    /// Adds Apple's D3DMetal from the Game Porting Toolkit to a Wine 11 engine.
    static func overlay(d3dMetalFrom gptk: URL, onto engineRoot: URL, fileManager: FileManager) throws {
        let externalDest = engineRoot.appendingPathComponent("lib/external")
        if fileManager.fileExists(atPath: externalDest.path) {
            try fileManager.removeItem(at: externalDest)
        }
        try fileManager.copyItem(
            at: gptk.appendingPathComponent("lib/external"), to: externalDest)
        let windows = "lib/wine/x86_64-windows", unix = "lib/wine/x86_64-unix"
        for file in try fileManager.contentsOfDirectory(atPath: gptk.appendingPathComponent(unix).path) {
            // D3DMetal's parts are the ones whose Unix side is a link to its shared library.
            let link = gptk.appendingPathComponent(unix).appendingPathComponent(file)
            guard let destination = try? fileManager.destinationOfSymbolicLink(atPath: link.path),
                  destination.hasSuffix("libd3dshared.dylib") else { continue }
            let name = (file as NSString).deletingPathExtension
            let unixTarget = engineRoot.appendingPathComponent(unix).appendingPathComponent(file)
            try? fileManager.removeItem(at: unixTarget)
            try fileManager.createSymbolicLink(atPath: unixTarget.path, withDestinationPath: destination)
            let dll = gptk.appendingPathComponent(windows).appendingPathComponent(name + ".dll")
            let dllTarget = engineRoot.appendingPathComponent(windows).appendingPathComponent(name + ".dll")
            if fileManager.fileExists(atPath: dll.path) {
                try? fileManager.removeItem(at: dllTarget)
                try fileManager.copyItem(at: dll, to: dllTarget)
            }
        }
        // GPTK 4 ships only nvngx-on-metalfx.dll without a separate nvngx.dll;
        // alias it so games looking up nvngx.dll in system32 find it.
        let ngxTarget = engineRoot.appendingPathComponent(windows).appendingPathComponent("nvngx.dll")
        let metalfxDll = engineRoot.appendingPathComponent(windows).appendingPathComponent("nvngx-on-metalfx.dll")
        if !fileManager.fileExists(atPath: ngxTarget.path), fileManager.fileExists(atPath: metalfxDll.path) {
            try fileManager.copyItem(at: metalfxDll, to: ngxTarget)
        }
        let ngxUnix = engineRoot.appendingPathComponent(unix).appendingPathComponent("nvngx.so")
        let metalfxUnix = engineRoot.appendingPathComponent(unix).appendingPathComponent("nvngx-on-metalfx.so")
        if !fileManager.fileExists(atPath: ngxUnix.path),
           let dest = try? fileManager.destinationOfSymbolicLink(atPath: metalfxUnix.path) {
            try fileManager.createSymbolicLink(atPath: ngxUnix.path, withDestinationPath: dest)
        }
    }

    var gptkURL: URL {
        enginesRoot.appendingPathComponent("gptk-\(Self.gptkVersion)", isDirectory: true)
    }

    var dxvkURL: URL {
        enginesRoot.appendingPathComponent("dxvk-\(Self.dxvkVersion)", isDirectory: true)
    }

    /// Where DXVK's DLLs go inside a bottle, by the archive folder they come from.
    static func dxvkTargets(in bottle: Bottle) -> [(source: String, target: URL)] {
        let windows = bottle.driveC.appendingPathComponent("windows")
        return [("x64", windows.appendingPathComponent("system32")),
                ("x32", windows.appendingPathComponent("syswow64"))]
    }

    /// Copies DXVK's DLLs over the bottle's own. Call after Wine has set the bottle up.
    public func addDXVK(to bottle: Bottle) throws {
        for (source, target) in Self.dxvkTargets(in: bottle) where fileManager.fileExists(atPath: target.path) {
            for name in Self.dxvkLibraries {
                let destination = target.appendingPathComponent(name)
                if fileManager.fileExists(atPath: destination.path) { try fileManager.removeItem(at: destination) }
                try fileManager.copyItem(
                    at: dxvkURL.appendingPathComponent(source).appendingPathComponent(name), to: destination)
            }
        }
    }

    /// Removes DXVK's DLLs. Wine puts its own back on the next `wineboot --update`.
    public func removeDXVK(from bottle: Bottle) throws {
        for (_, target) in Self.dxvkTargets(in: bottle) {
            for name in Self.dxvkLibraries {
                let file = target.appendingPathComponent(name)
                if fileManager.fileExists(atPath: file.path) { try fileManager.removeItem(at: file) }
            }
        }
    }

    /// The engine a bottle with `backend` runs on. Throws if it needs installing first.
    public func engine(
        for backend: GraphicsBackend,
        base: Engine,
        macOSMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) throws -> Engine {
        if isARM64Build(base) {
            switch backend {
            case .dxmt, .wined3d:
                guard fileManager.isExecutableFile(atPath: base.wine.path) else {
                    throw InstallError.notBuilt(Self.arm64EngineName)
                }
                return base
            case .d3dmetal:
                guard macOSMajorVersion >= 27 else {
                    throw InstallError.metalFXUnsupported(
                        "ARM64 D3DMetal 4 requires macOS 27+ (found macOS \(macOSMajorVersion)). Use --graphics dxmt on arm64, or use Rosetta core/direct for D3DMetal 3.0.")
                }
                throw InstallError.unsupported(backend)
            case .dxvk:
                throw InstallError.unsupported(backend)
            }
        }
        switch backend {
        case .wined3d:
            return base
        case .dxmt:
            let engine = Engine(root: try dxmtEngineURL(base: base))
            guard fileManager.isExecutableFile(atPath: engine.wine.path) else {
                throw InstallError.notInstalled(backend)
            }
            return engine
        case .d3dmetal:
            let engine = Engine(root: isCrossOverBuild(base) ? d3dMetalEngineURL(base: base) : gptkURL)
            guard fileManager.isExecutableFile(atPath: engine.wine.path) else {
                throw InstallError.notInstalled(backend)
            }
            return engine
        case .dxvk:
            guard fileManager.fileExists(atPath: dxvkURL.path) else { throw InstallError.notInstalled(backend) }
            return base
        }
    }

    /// Makes sure the engine for `backend` exists, downloading what it needs.
    public func install(
        _ backend: GraphicsBackend,
        base: Engine,
        macOSMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) throws -> Engine {
        if isARM64Build(base) {
            // Mach9 bundles signed/notarized ARM64 DXMT inside itself; never overlay x86 DLLs.
            return try engine(for: backend, base: base, macOSMajorVersion: macOSMajorVersion)
        }
        switch backend {
        case .wined3d:
            return base
        case .dxvk:
            try fetch(Self.dxvk, to: dxvkURL, rootInArchive: "dxvk-macOS-async-\(Self.dxvkVersion)")
            return base
        case .d3dmetal:
            try fetch(Self.gptk, to: gptkURL, rootInArchive: "Game Porting Toolkit.app/Contents/Resources/wine")
            guard isCrossOverBuild(base) else { return Engine(root: gptkURL) }
            let target = d3dMetalEngineURL(base: base)
            if fileManager.isExecutableFile(atPath: Engine(root: target).wine.path) {
                return Engine(root: target)
            }
            let work = try makeWorkDirectory()
            defer { try? fileManager.removeItem(at: work) }
            let clone = work.appendingPathComponent("engine", isDirectory: true)
            try Self.run("/bin/cp", ["-Rc", base.root.path, clone.path])
            try Self.overlay(d3dMetalFrom: gptkURL, onto: clone, fileManager: fileManager)
            try fileManager.moveItem(at: clone, to: target)
            return Engine(root: target)
        case .dxmt:
            let target = try dxmtEngineURL(base: base)
            if fileManager.isExecutableFile(atPath: Engine(root: target).wine.path) {
                return Engine(root: target)
            }
            let tuned = isTunedBuild(base)
            if tuned, !fileManager.fileExists(
                atPath: tunedDXMTURL.appendingPathComponent("x86_64-unix/winemetal.so").path) {
                throw InstallError.notBuilt(Self.tunedDXMTName)
            }
            try fileManager.createDirectory(at: enginesRoot, withIntermediateDirectories: true)

            // Build in a temporary folder and move into place, so an
            // interrupted install never leaves a half-made engine behind.
            let work = try makeWorkDirectory()
            defer { try? fileManager.removeItem(at: work) }

            // The tuned line's DXMT was built on this Mac; the standard one is a release download.
            var unpacked = tunedDXMTURL
            if !tuned {
                let archive = work.appendingPathComponent("dxmt.tar.gz")
                try Self.download(Self.dxmt, to: archive)
                unpacked = work.appendingPathComponent("dxmt", isDirectory: true)
                try fileManager.createDirectory(at: unpacked, withIntermediateDirectories: true)
                try Self.run("/usr/bin/tar", ["-xzf", archive.path, "-C", unpacked.path, "--strip-components", "1"])
            }

            let clone = work.appendingPathComponent("engine", isDirectory: true)
            // -c makes an APFS copy-on-write clone: instant and uses no extra disk.
            try Self.run("/bin/cp", ["-Rc", base.root.path, clone.path])
            try Self.overlay(dxmt: unpacked, onto: clone, fileManager: fileManager)
            try fileManager.moveItem(at: clone, to: target)
            return Engine(root: target)
        }
    }

    /// Downloads and unpacks an archive, keeping `rootInArchive` as `destination`.
    /// Does nothing if `destination` already exists.
    func fetch(_ item: PinnedDownload, to destination: URL, rootInArchive: String) throws {
        if fileManager.fileExists(atPath: destination.path) { return }
        try fileManager.createDirectory(at: enginesRoot, withIntermediateDirectories: true)
        let work = try makeWorkDirectory()
        defer { try? fileManager.removeItem(at: work) }
        let archive = work.appendingPathComponent("archive")
        try Self.download(item, to: archive)
        try Self.run("/usr/bin/tar", ["-xf", archive.path, "-C", work.path])
        try fileManager.moveItem(at: work.appendingPathComponent(rootInArchive), to: destination)
    }

    /// Copies DXMT's DLLs over the engine's own, one folder per architecture.
    /// Throws if zero files were overlaid (e.g., if `engineRoot` is not a valid Wine tree).
    static func overlay(dxmt: URL, onto engineRoot: URL, fileManager: FileManager) throws {
        var overlaid = 0
        for arch in ["x86_64-windows", "i386-windows", "x86_64-unix"] {
            let source = dxmt.appendingPathComponent(arch)
            let destination = engineRoot.appendingPathComponent("lib/wine/\(arch)")
            guard fileManager.fileExists(atPath: source.path),
                  fileManager.fileExists(atPath: destination.path) else { continue }
            for file in try fileManager.contentsOfDirectory(atPath: source.path) {
                let target = destination.appendingPathComponent(file)
                if fileManager.fileExists(atPath: target.path) {
                    try fileManager.removeItem(at: target)
                }
                try fileManager.copyItem(at: source.appendingPathComponent(file), to: target)
                overlaid += 1
            }
        }
        guard overlaid > 0 else {
            throw InstallError.commandFailed("dxmt-overlay", 1)
        }
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Downloads `url`, giving up on a dead or stalled connection instead of
    /// waiting forever.
    static func download(_ url: URL, to destination: URL) throws {
        try run("/usr/bin/curl", [
            "-sSL", "--fail", "--connect-timeout", "20",
            "--speed-limit", "1000", "--speed-time", "40",
            // Also when the connection drops halfway, which plain --retry ignores.
            "--retry", "3", "--retry-delay", "2", "--retry-all-errors",
            "-o", destination.path, url.absoluteString,
        ])
    }

    /// Called with 0 to 100 while a large archive downloads.
    public static var onDownloadProgress: ((Int) -> Void)?

    static func percent(of size: Int64, total: Int64) -> Int {
        total > 0 ? Int(min(100, max(0, size * 100 / total))) : 0
    }

    static func download(_ item: PinnedDownload, to destination: URL) throws {
        var timer: DispatchSourceTimer?
        if item.bytes > 0, let report = onDownloadProgress {
            let t = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            t.schedule(deadline: .now() + 1, repeating: 1)
            t.setEventHandler {
                let attributes = try? FileManager.default.attributesOfItem(atPath: destination.path)
                report(percent(of: (attributes?[.size] as? Int64) ?? 0, total: item.bytes))
            }
            t.resume()
            timer = t
        }
        defer { timer?.cancel() }
        try download(item.url, to: destination)
        if item.bytes > 0 {
            timer?.cancel()
            onDownloadProgress?(100)
        }
        try verify(destination, sha256: item.sha256)
    }

    static func verify(_ file: URL, sha256 expected: String) throws {
        let actual = try sha256(of: file)
        guard actual == expected else { throw InstallError.checksumMismatch(expected: expected, actual: actual) }
    }

    /// A temporary folder next to the engines, named after this process so a
    /// later run can tell whether it was abandoned.
    func makeWorkDirectory() throws -> URL {
        let work = enginesRoot.appendingPathComponent(".install-\(getpid())-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
        return work
    }

    /// Deletes temporary folders left by a setup that was quit or crashed.
    func removeAbandonedWork() {
        for name in (try? fileManager.contentsOfDirectory(atPath: enginesRoot.path)) ?? []
        where name.hasPrefix(".install-") {
            guard let pid = pid_t(name.dropFirst(".install-".count).prefix { $0 != "-" }), pid > 0,
                  kill(pid, 0) != 0, errno == ESRCH else { continue }
            try? fileManager.removeItem(at: enginesRoot.appendingPathComponent(name))
        }
    }

    static func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            if executable.hasSuffix("/curl") {
                // 23: could not write the file, which in practice is a full disk.
                if process.terminationStatus == 23 { throw InstallError.notEnoughDiskSpace(neededGB: 5) }
                throw InstallError.downloadFailed(process.terminationStatus)
            }
            throw InstallError.commandFailed(
                URL(fileURLWithPath: executable).lastPathComponent, process.terminationStatus)
        }
    }
}

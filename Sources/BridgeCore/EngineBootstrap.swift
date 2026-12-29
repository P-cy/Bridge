import Foundation

/// First-run setup on a fresh Mac: downloads the Wine engine, creates the
/// default bottle and installs Steam.
public struct EngineBootstrap {
    /// Bridge's own build of the Wine source inside CrossOver, made by
    /// Tools/core-engine/build-standard.sh. Unlike upstream Wine it can run
    /// D3DMetal, which DirectX 12 games need.
    static let engine = PinnedDownload(
        url: URL(string: "https://github.com/P-cy/Bridge/releases/download/engine-cxwine-11.0-r2/cxwine-11.0-macos-x64.tar.xz")!,
        sha256: "4163229f61edef1f0fc818843b63986686b4b10cc83d8c5a20ae13a5804fa86b",
        bytes: 80_375_000
    )

    /// Setup downloads about 350 MB and Steam unpacks to more than 1 GB.
    static let neededDiskGB = 5

    public enum SetupStep: Equatable {
        case downloadingWine
        case extractingWine
        case creatingBottle
        case preparingGraphics(GraphicsBackend)
        case initializingWindows
        case installingSteam

        public func localizedMessage(thai: Bool) -> String {
            switch self {
            case .downloadingWine:
                return thai ? "กำลังดาวน์โหลดตัวรันเกม Wine 11 (~80 MB)…" : "Downloading Wine 11 (~80 MB)…"
            case .extractingWine:
                return thai ? "กำลังแตกไฟล์ตัวรันเกม…" : "Extracting Wine 11 runtime…"
            case .creatingBottle:
                return thai ? "กำลังสร้างพื้นที่สำหรับ Steam…" : "Creating Steam environment…"
            case .preparingGraphics(let backend):
                if backend == .d3dmetal {
                    return thai ? "กำลังดาวน์โหลดและเตรียมตัวแปลงกราฟิก (~240 MB)…" : "Downloading and preparing graphics runtime (~240 MB)…"
                }
                return thai ? "กำลังเตรียมตัวแปลงกราฟิก…" : "Preparing graphics runtime…"
            case .initializingWindows:
                return thai ? "กำลังตั้งค่าระบบเริ่มต้น…" : "Initializing runtime files…"
            case .installingSteam:
                return thai ? "กำลังดาวน์โหลดและติดตั้ง Steam…" : "Downloading and installing Steam…"
            }
        }
    }

    public let installer: GraphicsInstaller
    public let store: BottleStore
    private let fileManager: FileManager

    public init(
        installer: GraphicsInstaller = .default(),
        store: BottleStore = .default(),
        fileManager: FileManager = .default
    ) {
        self.installer = installer
        self.store = store
        self.fileManager = fileManager
    }

    /// True if Rosetta 2 is installed on this Apple Silicon Mac.
    public static func isRosettaInstalled(fileManager: FileManager = .default) -> Bool {
        #if arch(arm64)
        return fileManager.fileExists(atPath: "/Library/Apple/usr/share/rosetta/rosetta")
            || fileManager.fileExists(atPath: "/Library/Apple/usr/libexec/oah/libRosettaRuntime")
        #else
        return true
        #endif
    }

    /// True if any usable Bridge-managed Wine engine is already installed.
    public func hasUsableWineEngine() -> Bool {
        managedBaseEngine() != nil
    }

    /// Locates an already-installed Bridge-managed Wine engine under `installer.enginesRoot`
    /// (never picks shared Homebrew/system prefixes like `/opt/homebrew`).
    public func managedBaseEngine() -> Engine? {
        let candidates = [
            installer.directEngineURL,
            installer.coreEngineURL,
            installer.crossOverEngineURL,
            installer.upstreamWineEngineURL,
        ]
        for dir in candidates {
            let engine = Engine(root: dir)
            if fileManager.isExecutableFile(atPath: engine.wine.path),
               fileManager.fileExists(atPath: dir.appendingPathComponent("lib/wine").path)
            {
                return engine
            }
        }
        return nil
    }

    /// Downloads and extracts the pinned Wine 11 runtime into `Engines/`
    /// if no Bridge-managed engine is present on this Mac.
    @discardableResult
    public func ensureBaseEngine(onStep: ((SetupStep) -> Void)? = nil) throws -> Engine {
        if let existing = managedBaseEngine() { return existing }

        let stage = try installer.makeWorkDirectory()
        defer { try? fileManager.removeItem(at: stage) }

        let archive = stage.appendingPathComponent("wine11.tar.xz")
        onStep?(.downloadingWine)
        if let local = ProcessInfo.processInfo.environment["BRIDGE_ENGINE_ARCHIVE"], !local.isEmpty {
            // For installing without a connection, and for testing a new build.
            try fileManager.copyItem(at: URL(fileURLWithPath: local), to: archive)
            try GraphicsInstaller.verify(archive, sha256: Self.engine.sha256)
        } else {
            try GraphicsInstaller.download(Self.engine, to: archive)
        }

        onStep?(.extractingWine)
        try GraphicsInstaller.run("/usr/bin/tar", ["-xf", archive.path, "-C", stage.path])

        guard let wineRoot = Self.locateExtractedWineRoot(in: stage, fileManager: fileManager) else {
            throw Engine.LocateError.notFound([stage.path])
        }

        let target = installer.crossOverEngineURL
        if fileManager.fileExists(atPath: target.path) {
            try fileManager.removeItem(at: target)
        }
        try fileManager.moveItem(at: wineRoot, to: target)
        return Engine(root: target)
    }

    /// Finds the directory inside an extracted Wine archive that contains `bin/wine` or `bin/wine64`.
    static func locateExtractedWineRoot(in directory: URL, fileManager: FileManager = .default) -> URL? {
        if isWineRoot(directory, fileManager: fileManager) { return directory }
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        for case let candidate as URL in enumerator {
            if isWineRoot(candidate, fileManager: fileManager) {
                return candidate
            }
        }
        return nil
    }

    private static func isWineRoot(_ dir: URL, fileManager: FileManager) -> Bool {
        let hasBinary = fileManager.isExecutableFile(atPath: dir.appendingPathComponent("bin/wine").path)
            || fileManager.isExecutableFile(atPath: dir.appendingPathComponent("bin/wine64").path)
        let hasWineLibs = fileManager.fileExists(atPath: dir.appendingPathComponent("lib/wine").path)
        return hasBinary && hasWineLibs
    }

    /// Selects the safest verified graphics backend for a fresh Steam bottle.
    ///
    /// Modern 64-bit Steam crashes on Apple's legacy Wine 7.7 (`gptk-3.0-3`), so
    /// `d3dmetal` is only chosen automatically when running on a CrossOver-source
    /// Wine 11 engine (`cxwine-11.0` / `core` / `direct`) that overlays D3DMetal 3.0
    /// onto Wine 11. On upstream Wine 11 (`wine-11.0`), `dxmt` (v0.81 + MetalFX)
    /// keeps Steam and DirectX 10/11 titles working cleanly.
    public func preferredBackend(
        for base: Engine,
        macOSMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> GraphicsBackend {
        if macOSMajor >= 26 && installer.isCrossOverBuild(base) {
            return .d3dmetal
        }
        return .dxmt
    }

    static func windowsReadyMarker(in bottle: Bottle) -> URL {
        bottle.url.appendingPathComponent(".windows-ready")
    }

    /// True until the Windows files were made completely. A setup that was cut off
    /// leaves half of them behind, so the folder being there proves nothing.
    /// Steam is installed only after they are ready.
    func needsWindowsFiles(_ bottle: Bottle) -> Bool {
        !fileManager.fileExists(atPath: Self.windowsReadyMarker(in: bottle).path) && !Steam.isInstalled(in: bottle)
    }

    /// Fails early when the disk is too full, instead of halfway through a download.
    private func checkDiskSpace() throws {
        try fileManager.createDirectory(at: installer.enginesRoot, withIntermediateDirectories: true)
        let values = try? installer.enginesRoot.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let free = values?.volumeAvailableCapacityForImportantUsage, free > 0 else { return }
        if free < Int64(Self.neededDiskGB) * 1_000_000_000 {
            throw GraphicsInstaller.InstallError.notEnoughDiskSpace(neededGB: Self.neededDiskGB)
        }
    }

    /// Complete first-run setup: ensures Wine runtime, creates the default `steam`
    /// bottle with the best verified backend for this macOS version, initializes
    /// Windows prefix files, populates NGX if MetalFX is enabled, and installs Steam.
    @discardableResult
    public func setupSteamBottle(
        name: String = "steam",
        graphics: GraphicsBackend? = nil,
        macOSMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
        onStep: ((SetupStep) -> Void)? = nil,
        onProgress: ((String) -> Void)? = nil
    ) throws -> Bottle {
        let emit: (SetupStep) -> Void = { step in
            onStep?(step)
            onProgress?(step.localizedMessage(thai: false))
        }

        installer.removeAbandonedWork()
        try checkDiskSpace()
        let base = try ensureBaseEngine(onStep: emit)
        let preferredLine: EngineLine = installer.isDirectBuild(base) ? .direct : .standard
        let chosenBackend = graphics ?? preferredBackend(for: base, macOSMajor: macOSMajor)
        let metalFXSupported = (try? GraphicsInstaller.validateMetalFX(
            for: BottleConfig(graphics: chosenBackend, engine: preferredLine, metalFX: true),
            macOSMajorVersion: macOSMajor)) != nil

        let bottle: Bottle
        if let existing = try? store.load(name) {
            bottle = existing
        } else {
            emit(.creatingBottle)
            bottle = try store.create(
                name,
                config: BottleConfig(
                    graphics: chosenBackend,
                    engine: preferredLine,
                    metalFX: metalFXSupported,
                    directScanout: preferredLine == .direct
                )
            )
        }

        emit(.preparingGraphics(bottle.config.graphics))
        let activeBase = try installer.baseEngine(for: bottle.config.engine)
        let engine = try installer.install(bottle.config.graphics, base: activeBase)

        let runner = WineRunner(engine: engine, bottle: bottle)
        if needsWindowsFiles(bottle) {
            emit(.initializingWindows)
            // Wine writes this file early. After a setup that was cut off it makes
            // Wine believe that the Windows files are complete.
            try? fileManager.removeItem(at: bottle.url.appendingPathComponent(".update-timestamp"))
            let status = try runner.initialize()
            try runner.waitUntilIdle()
            guard status == 0 else {
                throw GraphicsInstaller.InstallError.commandFailed("Preparing Windows", status)
            }
            try Data().write(to: Self.windowsReadyMarker(in: bottle))
        }

        if bottle.config.metalFX {
            try? installer.ensureNGXInstalled(in: bottle, engine: engine)
        }

        if !Steam.isInstalled(in: bottle) {
            emit(.installingSteam)
            try Steam(runner: runner).install()
        }
        return bottle
    }
}

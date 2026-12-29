import Foundation

/// Builds the environment and runs Windows programs inside a bottle.
public struct WineRunner {
    public let engine: Engine
    public let bottle: Bottle

    public init(engine: Engine, bottle: Bottle) {
        self.engine = engine
        self.bottle = bottle
    }

    /// DLL overrides a graphics backend needs. DXMT and D3DMetal need none:
    /// their DLLs are the built-in ones of their own engine (see `GraphicsInstaller`).
    static func dllOverrides(for backend: GraphicsBackend) -> [String: String] {
        switch backend {
        case .wined3d:
            return [:]
        case .dxmt, .d3dmetal:
            // Steam's in-game overlay patches Direct3D's internals in a way these
            // two layers do not survive: games crash at start-up with it loaded.
            return ["gameoverlayrenderer": "d", "gameoverlayrenderer64": "d"]
        case .dxvk:
            return ["d3d10core": "n,b", "d3d11": "n,b"]
        }
    }

    /// The environment for a program in this bottle. Later sources win:
    /// base < bridge defaults < bottle config < `extra`.
    public func environment(
        base: [String: String] = ProcessInfo.processInfo.environment,
        extra: [String: String] = [:]
    ) -> [String: String] {
        var env = base
        env["WINEPREFIX"] = bottle.url.path
        // Hide Wine's "fixme" noise; real errors still reach the log. The sync
        // channel is off too: a program that outlives its wineserver repeats one
        // sync error without end and fills the disk by about a gigabyte in minutes.
        env["WINEDEBUG"] = base["WINEDEBUG"] ?? "fixme-all,err-sync"
        // Rosetta 2 flags apply only to x86_64 Wine engines; ARM64+FEX engines
        // use hardware TSO stay-on instead of Rosetta.
        if engine.isARM64Native {
            env["FEX_HARDWARE_TSO_STAY_ON"] = base["FEX_HARDWARE_TSO_STAY_ON"] ?? "1"
        } else {
            env["ROSETTA_ADVERTISE_AVX"] = base["ROSETTA_ADVERTISE_AVX"] ?? "1"
        }
        if bottle.config.graphics == .dxvk {
            // This DXVK build can compile shaders in the background instead of
            // freezing the game each time a new effect first appears.
            env["DXVK_ASYNC"] = "1"
        }
        env["DOTNET_EnableWriteXorExecute"] = "0"
        // Let Wine find the macOS libraries that sit next to it (FreeType,
        // GnuTLS, MoltenVK, ...) even when the build has no search path baked in.
        let libraries = engine.root.appendingPathComponent("lib").path
        env["DYLD_FALLBACK_LIBRARY_PATH"] = ([libraries] + [base["DYLD_FALLBACK_LIBRARY_PATH"]].compactMap { $0 }
            + ["/usr/lib"]).joined(separator: ":")
        // Faster thread synchronisation, where the engine has it. Games that
        // use many threads run noticeably smoother with it.
        if engine.supportsMSync { env["WINEMSYNC"] = base["WINEMSYNC"] ?? "1" }
        if FileManager.default.fileExists(atPath: engine.d3dShared.path) {
            env["CX_APPLEGPTK_LIBD3DSHARED_PATH"] = engine.d3dShared.path
        }
        // Tell CrossOver-patched Wine which graphics backend is active.
        // Without "d3dmetal" here, win32u does not advertise hardware GPU
        // scheduling (CW HACK 24905), which DLSS Frame Generation checks for.
        env["CX_ACTIVE_GRAPHICS_BACKEND"] = bottle.config.graphics.rawValue
        if bottle.config.metalFX {
            switch bottle.config.graphics {
            case .d3dmetal:
                env["D3DM_ENABLE_METALFX"] = "1"
                if let bias = bottle.config.metalFXLodBias {
                    env["D3DM_LOD_BIAS"] = String(format: "%.2f", bias)
                }
            case .dxmt:
                env["DXMT_ENABLE_NVEXT"] = "1"
            case .wined3d, .dxvk:
                break
            }
        }
        if bottle.config.directScanout, engine.supportsDirectScanout {
            env["WINEMAC_DIRECT_SCANOUT"] = "1"
        }
        if !bottle.config.mouselookExecutables.isEmpty, engine.supportsMouselook {
            env["WINEMAC_MOUSELOOK"] = bottle.config.mouselookExecutables.joined(separator: ";")
            env["WINEMAC_INPUT_VARIANT"] = base["WINEMAC_INPUT_VARIANT"] ?? "precise"
        }
        if engine.supportsGameModeExec, !bottle.config.gameModeExecutables.isEmpty {
            let active = bottle.config.gameModeExecutables.filter {
                GameModeBundle(engine: engine, executable: $0).isInstalled
            }
            if !active.isEmpty {
                env["WINE_GAME_MODE"] = active.joined(separator: ",")
            }
        }

        var overrides = Self.dllOverrides(for: bottle.config.graphics)
        overrides.merge(bottle.config.dllOverrides) { _, new in new }
        // Stop Wine from prompting to download Mono/Gecko on first run.
        overrides["mscoree"] = overrides["mscoree"] ?? "d"
        overrides["mshtml"] = overrides["mshtml"] ?? "d"
        env["WINEDLLOVERRIDES"] = overrides.keys.sorted()
            .map { "\($0)=\(overrides[$0]!)" }
            .joined(separator: ";")

        env.merge(bottle.config.environment) { _, new in new }
        env.merge(extra) { _, new in new }
        return env
    }

    /// Runs `wine <arguments>` in the bottle and waits for it to exit.
    /// Output goes to this process's stdout/stderr, or to `logFile` if given.
    @discardableResult
    public func run(
        _ arguments: [String],
        extraEnvironment: [String: String] = [:],
        workingDirectory: URL? = nil,
        logFile: URL? = nil,
        appendLog: Bool = false
    ) throws -> Int32 {
        let process = Process()
        process.executableURL = engine.wine
        process.arguments = arguments
        process.environment = environment(extra: extraEnvironment)
        process.currentDirectoryURL = workingDirectory

        var openedHandle: FileHandle?
        if let logFile {
            try FileManager.default.createDirectory(
                at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !appendLog || !FileManager.default.fileExists(atPath: logFile.path) {
                FileManager.default.createFile(atPath: logFile.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: logFile)
            if appendLog {
                _ = try? handle.seekToEnd()
            }
            openedHandle = handle
            process.standardOutput = handle
            process.standardError = handle
        }
        defer { try? openedHandle?.close() }

        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// Creates or updates the Windows files in the bottle (`wineboot`).
    public func initialize() throws -> Int32 {
        let status = try run(["wineboot", "--init"], logFile: bottle.logs.appendingPathComponent("wineboot.log"))
        try bottle.keepFoldersInside()
        return status
    }

    /// Blocks until no Wine process is left running in this bottle.
    public func waitUntilIdle() throws {
        let process = Process()
        process.executableURL = engine.wineserver
        process.arguments = ["-w"]
        process.environment = environment()
        try process.run()
        process.waitUntilExit()
    }

    /// Like `waitUntilIdle()`, but gives up after `timeout` seconds and returns false.
    public func waitUntilIdle(timeout: TimeInterval) throws -> Bool {
        let process = Process()
        process.executableURL = engine.wineserver
        process.arguments = ["-w"]
        process.environment = environment()
        try process.run()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        guard process.isRunning else { return true }
        // This is only the waiting helper, not the bottle's own wineserver.
        process.terminate()
        return false
    }

    /// Ends programs left behind in this bottle after its wineserver was killed.
    ///
    /// Nothing else can stop them: a new wineserver does not know about them,
    /// and they keep the processor busy. Returns how many were ended.
    @discardableResult
    public func clearStranded(settle: TimeInterval = 1.5) -> Int {
        func stranded() -> Set<pid_t> {
            Self.strandedPIDs(ProcessProbe.pids(inPrefix: bottle.url.path)
                .map { ($0, ProcessProbe.arguments($0)) })
        }
        // A program that is just starting has no wineserver for a moment either.
        let first = stranded()
        guard !first.isEmpty else { return 0 }
        Thread.sleep(forTimeInterval: settle)
        let still = first.intersection(stranded())
        for pid in still { kill(pid, SIGKILL) }
        return still.count
    }

    /// The Windows programs in `processes`, or none while a wineserver is among them.
    static func strandedPIDs(_ processes: [(pid: pid_t, arguments: [String])]) -> Set<pid_t> {
        func isServer(_ arguments: [String]) -> Bool {
            arguments.prefix { !$0.contains("=") }.contains { $0.hasSuffix("wineserver") }
        }
        guard !processes.contains(where: { isServer($0.arguments) }) else { return [] }
        return Set(processes.filter { process in
            process.arguments.prefix { !$0.hasPrefix("WINEPREFIX=") }
                .contains { $0.lowercased().hasSuffix(".exe") }
        }.map(\.pid))
    }

    /// Stops every Wine process belonging to this bottle.
    public func shutdown() throws {
        clearStranded()
        let process = Process()
        process.executableURL = engine.wineserver
        process.arguments = ["-k"]
        process.environment = environment()
        try process.run()
        process.waitUntilExit()
    }
}

import ArgumentParser
import BridgeCore
import Foundation

struct BridgeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "bridge",
        abstract: "Run Windows games on a Mac through Wine.",
        subcommands: [
            SetupCommand.self,
            Doctor.self,
            ReportCommand.self,
            BottleCommand.self,
            GraphicsCommand.self,
            EngineCommand.self,
            MetalFXCommand.self,
            DirectCommand.self,
            CoolCommand.self,
            DisplayCommand.self,
            GameModeCommand.self,
            RuntimeCommand.self,
            RecipeCommand.self,
            InspectCommand.self,
            CustomCommand.self,
            SnapshotCommand.self,
            PlayCommand.self,
            SteamCommand.self,
            BattleNetCommand.self,
            EpicCommand.self,
            MKSSCommand.self,
            BenchCommand.self,
            Run.self,
            Kill.self,
            Hud.self,
            NoticeCommand.self,
        ]
    )
}

struct ReportCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "report",
        abstract: "Generate a privacy-redacted Markdown diagnostics report for GitHub Issues.")
    @Argument(help: "Optional bottle name (defaults to 'steam' if present).") var bottle: String?
    @Flag(help: "Copy the report directly to the macOS clipboard.") var copy = false

    func run() throws {
        let store = BottleStore.default()
        let loaded: Bottle?
        if let bottle {
            loaded = try store.load(bottle)
        } else {
            loaded = try? store.load("steam")
        }
        let report = DiagnosticsReport.generate(bottle: loaded)
        if copy {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pbcopy")
            let pipe = Pipe()
            process.standardInput = pipe
            try process.run()
            pipe.fileHandleForWriting.write(Data(report.utf8))
            try? pipe.fileHandleForWriting.close()
            process.waitUntilExit()
            print("Copied privacy-redacted diagnostics report to clipboard.")
        } else {
            print(report)
        }
    }
}

struct CustomCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "custom",
        abstract: "Add, list, remove, and play standalone Windows .exe games.",
        subcommands: [List.self, Add.self, Remove.self, Play.self]
    )

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List custom Windows executables.")
        func run() {
            let items = CustomGameStore.default().list()
            if items.isEmpty {
                print("No custom games added yet. Add one with: bridge custom add steam /path/to/Game.exe")
                return
            }
            for item in items {
                print("\(item.id)\t[\(item.bottleName)]\t\(item.name)\t\(item.executablePath)")
            }
        }
    }

    struct Add: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Register a Windows .exe in your Bridge library.")
        @Argument var bottle: String
        @Argument(help: "Path to the Windows .exe file.") var executable: String
        @Option(help: "Display name (defaults to filename).") var name: String?
        @Argument(parsing: .postTerminator, help: "Optional launch arguments.") var arguments: [String] = []

        func run() throws {
            _ = try BottleStore.default().load(bottle)
            let extra = arguments
            let added = try CustomGameStore.default().add(
                executablePath: executable,
                name: name,
                bottleName: bottle,
                arguments: extra
            )
            print("Added '\(added.name)' (id: \(added.id)) using bottle '\(added.bottleName)'.")
        }
    }

    struct Remove: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Remove a custom game by ID or name.")
        @Argument var query: String

        func run() throws {
            let removed = try CustomGameStore.default().remove(idOrName: query)
            if removed {
                print("Removed '\(query)'.")
            } else {
                throw ValidationError("No custom game found matching '\(query)'.")
            }
        }
    }

    struct Play: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Launch a registered custom Windows .exe.")
        @Argument(help: "Custom game ID or display name.") var query: String

        func run() throws {
            guard let game = CustomGameStore.default().find(query) else {
                throw ValidationError("No custom game found matching '\(query)'.")
            }
            let analysis = AutoOptimizer.analyze(path: game.executableURL)
            try prepareGraphics(of: game.bottleName, for: analysis.recommendedBackend, game: game.name)
            let r = try runner(forBottle: game.bottleName)
            if let ac = analysis.antiCheat {
                print("Warning: \(ac.name) detected in game files (\(ac.note))")
            }
            if !analysis.requiredRuntimes.isEmpty {
                let rtInstaller = RuntimeInstaller(runner: r)
                var newlyInstalled: [String] = []
                for rt in analysis.requiredRuntimes where (try? rtInstaller.install(rt)) == true {
                    newlyInstalled.append(rt.rawValue)
                }
                if !newlyInstalled.isEmpty {
                    print("Auto-installed missing runtime(s): \(newlyInstalled.joined(separator: ", "))")
                }
            }
            var extraEnv: [String: String] = [:]
            if analysis.recommendMetalFX, !r.bottle.config.metalFX, r.bottle.config.autoMetalFX {
                var probe = r.bottle.config
                probe.metalFX = true
                if (try? GraphicsInstaller.validateMetalFX(for: probe)) != nil {
                    switch r.bottle.config.graphics {
                    case .d3dmetal: extraEnv["D3DM_ENABLE_METALFX"] = "1"
                    case .dxmt: extraEnv["DXMT_ENABLE_NVEXT"] = "1"
                    case .dxvk, .wined3d: break
                    }
                }
            }
            let metalFXActive = r.bottle.config.metalFX
                || extraEnv["D3DM_ENABLE_METALFX"] == "1"
                || extraEnv["DXMT_ENABLE_NVEXT"] == "1"
            for fix in AutoOptimizer.applySafeFixes(for: analysis, in: r.bottle, metalFXActive: metalFXActive) {
                print("Auto-fix: \(fix)")
            }
            let safeName = game.name.replacingOccurrences(of: "/", with: "-")
            let log = r.bottle.logs.appendingPathComponent("custom-\(safeName).log")
            print("Launching \(game.name) (\(analysis.summary)). Log: \(log.path)")
            let started = Date()
            defer {
                // A launcher may hand over to the real game and end first.
                if !SteamThrottle(bottle: r.bottle).hasRunningGame() {
                    QuickExit(bottle: r.bottle).record(game: game.name, ranFor: Date().timeIntervalSince(started))
                }
            }
            r.clearStranded()
            let status = try HotCorners().paused(if: r.bottle.config.pauseHotCorners) {
                try r.run(
                    [game.executablePath] + game.arguments,
                    extraEnvironment: extraEnv,
                    workingDirectory: game.effectiveWorkingDirectory,
                    logFile: log
                )
            }
            if status != 0 { throw ExitCode(status) }
        }
    }
}

struct InspectCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "inspect",
        abstract: "Analyze any installed Steam game or Windows .exe for engine, DirectX API, DLSS, runtimes, and anti-cheat.")
    @Argument(help: "Bottle name (for Steam AppID) or direct path to a game folder / .exe.") var target: String
    @Argument(help: "Optional Steam AppID when first argument is a bottle name.") var appID: Int?

    func run() throws {
        let path: URL
        if let appID {
            let b = try BottleStore.default().load(target)
            guard let dir = SteamLibrary(bottle: b).installDirectory(forAppID: appID) else {
                throw ValidationError("Steam AppID \(appID) is not installed in bottle '\(target)'.")
            }
            path = dir
        } else {
            path = URL(fileURLWithPath: (target as NSString).expandingTildeInPath)
            guard FileManager.default.fileExists(atPath: path.path) else {
                throw ValidationError("File or folder not found: \(path.path)")
            }
        }
        let result = AutoOptimizer.analyze(path: path)
        print("Path:        \(path.path)")
        print("Engine:      \(result.engine.rawValue)\(result.unrealProjectName.map { " (\($0))" } ?? "")")
        print("Graphics:    \(result.graphicsAPIs.isEmpty ? "unknown" : result.graphicsAPIs.map(\.rawValue).joined(separator: ", "))")
        print("Upscalers:   DLSS=\(result.hasDLSS ? "yes" : "no"), FSR=\(result.hasFSR ? "yes" : "no")")
        print("Runtimes:    \(result.requiredRuntimes.isEmpty ? "none detected" : result.requiredRuntimes.map(\.rawValue).joined(separator: ", "))")
        print("Recommended: \(result.recommendedBackend.rawValue)\(result.recommendMetalFX ? " + MetalFX" : "")")
        if let ac = result.antiCheat {
            print("Anti-Cheat:  \(ac.name) (BLOCKED on macOS: \(ac.note))")
        } else {
            print("Anti-Cheat:  none detected")
        }
    }
}

extension GraphicsBackend: ExpressibleByArgument {}

struct SetupCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "setup",
        abstract: "First-run setup: download Wine 11 if needed, create the default Steam bottle, and install Steam.")
    @Option(help: "Bottle name to create or reuse (default: steam).") var bottle: String = "steam"
    @Option(help: "Graphics layer for a new bottle: d3dmetal or dxmt (default: the best one for this macOS).")
    var graphics: GraphicsBackend?

    func run() throws {
        guard EngineBootstrap.isRosettaInstalled() else {
            throw ValidationError("Rosetta 2 is required on Apple Silicon. Run: softwareupdate --install-rosetta --agree-to-license")
        }
        let boot = EngineBootstrap()
        print("Setup downloads Valve's Steam and, for DirectX 12, Apple's Game Porting Toolkit (repackaged by Gcenx).")
        print("Their own license terms apply. To leave out Apple's toolkit, use: bridge setup --graphics dxmt")
        var shown = 0
        GraphicsInstaller.onDownloadProgress = { percent in
            if percent < shown { shown = 0 }
            guard percent >= shown + 20 else { return }
            shown = percent
            print("  \(percent)%")
            fflush(stdout)
        }
        let ready = try boot.setupSteamBottle(name: bottle, graphics: graphics, onProgress: { print($0) })
        print("Ready! Launch Steam with: bridge steam launch \(ready.name)")
    }
}

struct RuntimeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "runtime",
        abstract: "Install Windows runtime dependencies (vcrun2022, vcrun2022_x86) into a bottle.",
        subcommands: [List.self, Install.self]
    )

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show available runtimes and install status.")
        @Argument var bottle: String

        func run() throws {
            let r = try runner(forBottle: bottle)
            let installer = RuntimeInstaller(runner: r)
            for rt in WindowsRuntime.allCases {
                let state = installer.isInstalled(rt) ? "installed" : "not installed"
                print("\(rt.rawValue)\t[\(state)]\t\(rt.displayName)")
            }
        }
    }

    struct Install: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Install a Windows runtime into a bottle.")
        @Argument var bottle: String
        @Argument(help: "Runtime ID: vcrun2022 or vcrun2022_x86") var runtime: String

        func run() throws {
            guard let rt = WindowsRuntime(rawValue: runtime) else {
                let choices = WindowsRuntime.allCases.map(\.rawValue).joined(separator: ", ")
                throw ValidationError("Unknown runtime '\(runtime)'. Choose one of: \(choices)")
            }
            let r = try runner(forBottle: bottle)
            print("Installing \(rt.displayName) into '\(bottle)' ...")
            let changed = try RuntimeInstaller(runner: r).install(rt)
            print(changed ? "Installed \(rt.rawValue)." : "\(rt.rawValue) is already installed.")
        }
    }
}

struct RecipeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "recipe",
        abstract: "Browse community JSON game recipes and check anti-cheat compatibility.",
        subcommands: [List.self, Info.self]
    )

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List all bundled and user game recipes.")
        func run() {
            let store = GameRecipeStore.shared
            for recipe in store.allRecipes() {
                let mfx = recipe.metalFX ? "+metalfx" : ""
                print("\(recipe.steamAppID)\t[\(recipe.status.rawValue)]\t\(recipe.recommendedBackend.rawValue)\(mfx)\t\(recipe.name) (\(recipe.id))")
            }
        }
    }

    struct Info: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Inspect compatibility, backend, and anti-cheat notes for a game.")
        @Argument(help: "Game recipe ID, name, or numeric Steam AppID.") var game: String

        func run() throws {
            let store = GameRecipeStore.shared
            let appID = Int(game)
            let recipe = appID.flatMap { store.recipe(forAppID: $0) } ?? store.recipe(named: game)
            let antiCheat = appID.flatMap { store.antiCheat(forAppID: $0) }
                ?? recipe.flatMap { store.antiCheat(forAppID: $0.steamAppID) }

            if let recipe {
                print("Name:       \(recipe.name) (AppID \(recipe.steamAppID))")
                print("Status:     \(recipe.status.rawValue)")
                print("Backend:    \(recipe.recommendedBackend.rawValue)\(recipe.metalFX ? " + MetalFX" : "")")
                if !recipe.launchArguments.isEmpty {
                    print("LaunchArgs: \(recipe.launchArguments.joined(separator: " "))")
                }
                if !recipe.requiredRuntimes.isEmpty {
                    print("Runtimes:   \(recipe.requiredRuntimes.joined(separator: ", "))")
                }
                if let notes = recipe.notes {
                    print("Notes:      \(notes)")
                }
            }
            if let antiCheat {
                let verdict = antiCheat.blocksMacOS ? "BLOCKED on macOS" : "Partial (offline/story only)"
                print("Anti-Cheat: \(antiCheat.antiCheat) (\(verdict))")
                print("Detail:     \(antiCheat.note)")
            }
            if recipe == nil && antiCheat == nil {
                print("No recipe or anti-cheat warning on file for '\(game)'. It has not been tested. Try it with: bridge play <bottle> <appID>")
            }
        }
    }
}

struct Doctor: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Show Wine engine, system health, 1080p display readiness, and bottle diagnostics.")
    @Flag(help: "Run full thermal, memory, display 1080p, shader cache, and live process diagnostics.")
    var deep = false
    @Option(help: "Inspect a specific bottle (used with --deep).")
    var bottle: String?

    func run() throws {
        let loaded = try bottle.map { try BottleStore.default().load($0) }
        if deep || loaded != nil {
            print(DoctorDiagnostics.inspect(bottle: loaded).formatted())
            return
        }
        let engine = try Engine.locate()
        print("engine:  \(engine.root.path)")
        print("version: \(try engine.version())")
        let installer = GraphicsInstaller.default()
        let core = (try? installer.baseEngine(for: .core)) != nil
        let direct = (try? installer.baseEngine(for: .direct)) != nil
        let arm64 = (try? installer.baseEngine(for: .arm64)) != nil
        let tuned = (try? installer.baseEngine(for: .tuned)) != nil
        print("core:    \(core ? installer.coreEngineURL.path : "not installed (optional, experimental)")")
        print("direct:  \(direct ? installer.directEngineURL.path : "not installed (optional, experimental)")")
        print("arm64:   \(arm64 ? installer.arm64EngineURL.path : "not installed (use: bridge bottle create <name> --engine arm64 --graphics dxmt)")")
        print("tuned:   \(tuned ? installer.tunedEngineURL.path : "not installed (optional, experimental)")")
        print("bottles: \(BottleStore.default().root.path)")
    }
}

struct BottleCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "bottle",
        abstract: "Manage bottles (isolated fake Windows installs).",
        subcommands: [Create.self, List.self, Env.self, Delete.self]
    )

    struct Env: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "env",
            abstract: "Show or change the environment variables a bottle's programs start with.",
            discussion: "Example: bridge bottle env games WINEMAC_MOUSELOOK=Game.exe\nWrite NAME= with nothing after it to remove a variable. With no settings, lists what is set.")
        @Argument var name: String
        @Argument(help: "Settings written as NAME=value.") var settings: [String] = []

        func run() throws {
            let store = BottleStore.default()
            var bottle = try store.load(name)
            for setting in settings {
                guard let equals = setting.firstIndex(of: "="), equals != setting.startIndex else {
                    throw ValidationError("Write each setting as NAME=value. Got: \(setting)")
                }
                let key = String(setting[..<equals]), value = String(setting[setting.index(after: equals)...])
                bottle.config.environment[key] = value.isEmpty ? nil : value
            }
            if !settings.isEmpty { try store.save(bottle) }
            for key in bottle.config.environment.keys.sorted() {
                print("\(key)=\(bottle.config.environment[key] ?? "")")
            }
        }
    }

    struct Create: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Create a bottle and set up Windows files in it.")
        @Argument var name: String
        @Option(help: "dxvk (DirectX 10/11, default), d3dmetal (DirectX 11/12), dxmt or wined3d.")
        var graphics: String = "dxvk"
        @Option(help: "standard (default), core, direct, tuned, or arm64. See: bridge engine list")
        var engine: String = "standard"
        @Flag(help: "Enable DLSS-to-MetalFX translation (dxmt or d3dmetal).")
        var metalfx = false

        func run() throws {
            guard let backend = GraphicsBackend(rawValue: graphics) else {
                throw ValidationError("Unknown graphics backend. Choose one of: dxvk, d3dmetal, dxmt, wined3d")
            }
            guard let line = EngineLine(rawValue: engine) else {
                throw ValidationError("Unknown engine. Choose one of: standard, core, direct, tuned, arm64")
            }
            let config = BottleConfig(graphics: backend, engine: line, metalFX: metalfx)
            if metalfx { try GraphicsInstaller.validateMetalFX(for: config) }
            if backend != .wined3d || line == .arm64 { print("Preparing the \(line.rawValue)/\(backend.rawValue) engine (downloads it the first time) ...") }
            let installer = GraphicsInstaller.default()
            let base: Engine
            if line == .arm64 {
                base = try installer.installARM64Base()
            } else {
                base = try installer.baseEngine(for: line)
            }
            let builtEngine = try installer.install(backend, base: base)
            let bottle = try BottleStore.default().create(name, config: config)
            print("Setting up Windows files in \(bottle.url.path) ...")
            let status = try WineRunner(engine: builtEngine, bottle: bottle).initialize()
            guard status == 0 else {
                print("wineboot failed with status \(status). See \(bottle.logs.path)/wineboot.log")
                throw ExitCode(status)
            }
            if backend == .dxvk { try installer.addDXVK(to: bottle) }
            print("Bottle '\(name)' is ready (graphics: \(backend.rawValue), engine: \(line.rawValue), metalFX: \(metalfx ? "on" : "off")).")
        }
    }

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List bottles.")

        func run() throws {
            for bottle in try BottleStore.default().list() {
                let mfx = bottle.config.metalFX ? "metalfx" : "-"
                print("\(bottle.name)\t\(bottle.config.graphics.rawValue)\t\(bottle.config.engine.rawValue)\t\(mfx)\t\(bottle.url.path)")
            }
        }
    }

    struct Delete: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Delete a bottle and everything installed in it.")
        @Argument var name: String
        @Flag(help: "Required. Confirms that the bottle's contents will be erased.") var yes = false

        func run() throws {
            let store = BottleStore.default()
            let bottle = try store.load(name)
            guard yes else {
                print("This erases \(bottle.url.path). Re-run with --yes to confirm.")
                throw ExitCode.failure
            }
            try? runner(forBottle: name).shutdown()
            try store.delete(name)
            print("Deleted '\(name)'.")
        }
    }
}

/// The runner for a bottle, on the engine its engine line and graphics backend need.
func runner(forBottle name: String) throws -> WineRunner {
    let bottle = try BottleStore.default().load(name)
    let installer = GraphicsInstaller.default()
    let engine = try installer.engine(
        for: bottle.config.graphics, base: try installer.baseEngine(for: bottle.config.engine))
    return WineRunner(engine: engine, bottle: bottle)
}

struct GraphicsCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "graphics",
        abstract: "Choose how a bottle translates DirectX.",
        subcommands: [Set.self]
    )

    struct Set: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Set a bottle's graphics backend, downloading it if needed.",
            discussion: "wined3d: built in, slow, old Direct3D only.\ndxvk: Direct3D 10/11 on Vulkan. Works with any Wine.\ndxmt: Direct3D 10/11 on Metal (v0.81). Needs a CrossOver-based Wine.\nd3dmetal: Apple D3DMetal 3.0 (DirectX 11/12 on Metal). Can switch in place on standard/core/tuned CrossOver Wine."
        )
        @Argument var bottle: String
        @Argument var backend: String

        func run() throws {
            guard let backend = GraphicsBackend(rawValue: backend) else {
                throw ValidationError("Unknown backend. Choose one of: wined3d, dxvk, dxmt, d3dmetal")
            }
            try switchGraphics(of: bottle, to: backend)
            print("Bottle '\(bottle)' now uses \(backend.rawValue).")
        }
    }
}

/// Puts the bottle in the graphics mode a game needs, so the player never has to
/// know there are two. A bottle set to WineD3D or DXVK by hand is left alone, and
/// if the other mode cannot be installed the game starts in the current one.
func prepareGraphics(of name: String, for wanted: GraphicsBackend?, game: String) throws {
    let bottle = try BottleStore.default().load(name)
    let current = bottle.config.graphics
    let choices: [GraphicsBackend] = [.d3dmetal, .dxmt]
    guard let wanted, wanted != current, choices.contains(wanted), choices.contains(current) else { return }
    // Setup installs D3DMetal only on macOS 26 and later.
    if wanted == .d3dmetal, ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 26 { return }
    let installer = GraphicsInstaller.default()
    guard let base = try? installer.baseEngine(for: bottle.config.engine),
          installer.family(of: current, base: base) == installer.family(of: wanted, base: base),
          !SteamThrottle(bottle: bottle).hasRunningGame()
    else { return }
    print("Setting up graphics for \(game) (\(wanted.rawValue)) ...")
    do {
        // Steam runs on the old engine, so it has to close first.
        try Steam(runner: try runner(forBottle: name)).quit()
        try switchGraphics(of: name, to: wanted)
    } catch {
        guard try BottleStore.default().load(name).config.graphics == current else { throw error }
        print("Could not switch (\(error)). Starting with \(current.rawValue).")
    }
}

/// Moves a bottle to another graphics backend. Stops everything running in it.
func switchGraphics(of name: String, to backend: GraphicsBackend) throws {
    let store = BottleStore.default()
    var bottle = try store.load(name)
    let installer = GraphicsInstaller.default(), base = try installer.baseEngine(for: bottle.config.engine)
    guard installer.family(of: backend, base: base) == installer.family(of: bottle.config.graphics, base: base) else {
        throw ValidationError(
            "'\(bottle.name)' uses \(bottle.config.graphics.rawValue), which runs on a different Wine version "
            + "than \(backend.rawValue). Switching would break the bottle. "
            + "Create a new one instead: bridge bottle create <name> --graphics \(backend.rawValue)")
    }
    let old = try? installer.engine(for: bottle.config.graphics, base: base)
    let engine = try installer.install(backend, base: base)

    let throttle = SteamThrottle(bottle: bottle)
    guard !throttle.hasRunningGame(), !throttle.isSteamRunning() else {
        throw GraphicsInstaller.InstallError.inUse(name)
    }
    let previous = bottle.config
    // Stop what is left on the old engine before the bottle changes engine.
    if let old { try? WineRunner(engine: old, bottle: bottle).shutdown() }
    if bottle.config.graphics == .dxvk { try installer.removeDXVK(from: bottle) }
    bottle.config.graphics = backend
    if bottle.config.metalFX, (try? GraphicsInstaller.validateMetalFX(for: bottle.config)) == nil {
        bottle.config.metalFX = false
    }
    try store.save(bottle)
    // Refresh the bottle's Windows files to match the new engine's DLLs.
    let status = try WineRunner(engine: engine, bottle: bottle)
        .run(["wineboot", "--update"], logFile: bottle.logs.appendingPathComponent("wineboot.log"))
    guard status == 0 else {
        // The next start has to try again instead of running on old files.
        bottle.config = previous
        try store.save(bottle)
        if previous.graphics == .dxvk { try installer.addDXVK(to: bottle) }
        throw GraphicsInstaller.InstallError.commandFailed("Updating the Windows files", status)
    }
    if backend == .dxvk { try installer.addDXVK(to: bottle) }
    try reinstallGameModeBundles(for: bottle, engine: engine)
}

func reinstallGameModeBundles(for bottle: Bottle, engine: Engine) throws {
    guard engine.supportsGameModeExec, !bottle.config.gameModeExecutables.isEmpty else { return }
    for exe in bottle.config.gameModeExecutables {
        let bundle = GameModeBundle(engine: engine, executable: exe)
        if !bundle.isInstalled {
            try bundle.install()
        }
    }
}

struct EngineCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "engine",
        abstract: "Choose which build of Wine a bottle runs on.",
        subcommands: [List.self, Set.self]
    )

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Show the engine lines and whether each is on this Mac.",
            discussion: "standard: Wine 11 from CrossOver 26.3's published source.\ncore: standard + 3 universal zero-pause patches (forked registry save, lock-free Unix dlopen + msync fix + WINE_GAME_MODE, win32u font fix). Works with both DXMT v0.81 and D3DMetal 3.0.\ntuned: full Recall patch set (custom Mac driver + DXMT fork).")

        func run() {
            let installer = GraphicsInstaller.default()
            for line in EngineLine.allCases {
                let state: String
                if let base = try? installer.baseEngine(for: line) {
                    let extras = [
                        base.isARM64Native ? "arm64-fex" : nil,
                        base.supportsMSync ? "msync" : nil,
                        base.supportsGameModeExec ? "gamemode" : nil,
                        base.supportsDirectScanout ? "direct" : nil,
                        base.supportsMouselook ? "mouselook" : nil,
                    ].compactMap { $0 }.joined(separator: ",")
                    state = extras.isEmpty ? base.root.path : "\(base.root.path) [\(extras)]"
                } else {
                    state = "not available"
                }
                print("\(line.rawValue)\t\(state)")
            }
        }
    }

    struct Set: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Move a bottle to another engine line. Stops everything running in it.")
        @Argument var bottle: String
        @Argument(help: "standard, core, direct, tuned, or arm64") var line: String

        func run() throws {
            guard let line = EngineLine(rawValue: line) else {
                throw ValidationError("Unknown engine. Choose one of: standard, core, direct, tuned, arm64")
            }
            try switchEngine(of: bottle, to: line)
            print("Bottle '\(bottle)' now runs on the \(line.rawValue) engine.")
        }
    }
}

/// Moves a bottle to another engine line, keeping its graphics backend.
func switchEngine(of name: String, to line: EngineLine) throws {
    let store = BottleStore.default()
    var bottle = try store.load(name)
    guard bottle.config.engine != line else { return }
    let installer = GraphicsInstaller.default(), backend = bottle.config.graphics
    let newBase = try installer.baseEngine(for: line)
    let oldBase = try? installer.baseEngine(for: bottle.config.engine)
    if let oldBase, installer.family(of: backend, base: oldBase) != installer.family(of: backend, base: newBase) {
        throw ValidationError(
            "'\(bottle.name)' uses \(backend.rawValue) on a different Wine version than the \(line.rawValue) "
            + "engine has. Moving it would break the bottle. Create a new one instead: "
            + "bridge bottle create <name> --graphics \(backend.rawValue) --engine \(line.rawValue)")
    }
    let old = oldBase.flatMap { try? installer.engine(for: backend, base: $0) }
    let engine = try installer.install(backend, base: newBase)

    if let old { try? WineRunner(engine: old, bottle: bottle).shutdown() }
    bottle.config.engine = line
    if bottle.config.metalFX, (try? GraphicsInstaller.validateMetalFX(for: bottle.config)) == nil {
        bottle.config.metalFX = false
    }
    try store.save(bottle)
    // Refresh the bottle's Windows files to match the new engine's DLLs.
    let status = try WineRunner(engine: engine, bottle: bottle)
        .run(["wineboot", "--update"], logFile: bottle.logs.appendingPathComponent("wineboot.log"))
    guard status == 0 else { throw ExitCode(status) }
    if backend == .dxvk { try installer.addDXVK(to: bottle) }
    try reinstallGameModeBundles(for: bottle, engine: engine)
}

struct MetalFXCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "metalfx",
        abstract: "Enable or disable DLSS-to-MetalFX upscaling (and optional D3DM_LOD_BIAS sharpness tuning).")
    @Argument var bottle: String
    @Argument(help: "on or off") var state: String
    @Option(help: "Optional D3DM_LOD_BIAS for D3DMetal (write with '=', e.g. --lod-bias=-0.5).")
    var lodBias: Double?

    func run() throws {
        guard state == "on" || state == "off" else { throw ValidationError("Use 'on' or 'off'.") }
        let store = BottleStore.default()
        var target = try store.load(bottle)
        let enable = state == "on"
        if enable {
            target.config.metalFX = true
            target.config.metalFXLodBias = lodBias
            try GraphicsInstaller.validateMetalFX(for: target.config)
            let installer = GraphicsInstaller.default()
            let base = try installer.baseEngine(for: target.config.engine)
            let engine = try installer.install(target.config.graphics, base: base)
            try store.save(target)
            try installer.ensureNGXInstalled(in: target, engine: engine)
            let envKey = target.config.graphics == .d3dmetal ? "D3DM_ENABLE_METALFX=1" : "DXMT_ENABLE_NVEXT=1"
            let biasNote = lodBias.map { String(format: ", D3DM_LOD_BIAS=%.2f", $0) } ?? ""
            print("MetalFX (DLSS translation) enabled for '\(bottle)' (\(envKey), CX_ACTIVE_GRAPHICS_BACKEND=\(target.config.graphics.rawValue)\(biasNote)).")
            print("Restart Steam or the game to apply. In-game, choose DLSS Quality/Balanced/Performance.")
        } else {
            target.config.metalFX = false
            target.config.metalFXLodBias = nil
            try store.save(target)
            print("MetalFX disabled for '\(bottle)'. Restart Steam or the game to apply.")
        }
    }
}

struct DirectCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "direct",
        abstract: "Enable or disable Direct scanout (WINEMAC_DIRECT_SCANOUT) and optional raw mouselook (requires 'direct' engine).")
    @Argument var bottle: String
    @Argument(help: "on or off") var state: String
    @Option(help: "Optional executable name(s) for raw mouselook, e.g. Palworld-Win64-Shipping.exe.")
    var mouselook: [String] = []

    func run() throws {
        guard state == "on" || state == "off" else { throw ValidationError("Use 'on' or 'off'.") }
        let store = BottleStore.default()
        var target = try store.load(bottle)
        let enable = state == "on"
        target.config.directScanout = enable
        if !mouselook.isEmpty {
            target.config.mouselookExecutables = enable ? mouselook : []
        } else if !enable {
            target.config.mouselookExecutables = []
        }
        try store.save(target)
        print("Direct scanout \(state) for '\(bottle)'" + (target.config.mouselookExecutables.isEmpty ? "." : " (mouselook: \(target.config.mouselookExecutables.joined(separator: ";")))."))
        if enable && target.config.engine != .direct {
            print("Note: switch this bottle to the 'direct' engine for WINEMAC_DIRECT_SCANOUT to take effect: bridge engine set \(bottle) direct")
        }
    }
}

struct CoolCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "cool",
        abstract: "Enable or disable Cool Gaming Session (auto native 1:2 Retina display + pause Stage Manager + light Steam flags; auto-restores on exit).")
    @Argument var bottle: String
    @Argument(help: "on or off") var state: String

    func run() throws {
        guard state == "on" || state == "off" else { throw ValidationError("Use 'on' or 'off'.") }
        let store = BottleStore.default()
        var target = try store.load(bottle)
        let enable = state == "on"
        target.config.coolSession = enable
        try store.save(target)
        if enable {
            let nativeNote = CoolSession.nativeRetinaLogicalSize().map { " (\($0.width)x\($0.height) native 1:2 Retina)" } ?? ""
            print("Cool Gaming Session enabled for '\(bottle)'\(nativeNote): switches to native 1:2 display, pauses Stage Manager, and passes -nofriendsui while playing (everything auto-restores on exit).")
        } else {
            print("Cool Gaming Session disabled for '\(bottle)'.")
        }
    }
}

struct SnapshotCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "snapshot",
        abstract: "Save, list, or restore bottle tuning snapshots (bottle.json, user.reg, game .ini configs).",
        subcommands: [Save.self, List.self, Restore.self]
    )

    struct Save: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Save a named tuning snapshot for a bottle.")
        @Argument var bottle: String
        @Argument(help: "Snapshot name, e.g. golden") var name: String

        func run() throws {
            let b = try BottleStore.default().load(bottle)
            let url = try BottleSnapshot(bottle: b).save(named: name)
            print("Saved snapshot '\(name)' for '\(bottle)' -> \(url.path)")
        }
    }

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List saved snapshots for a bottle.")
        @Argument var bottle: String

        func run() throws {
            let b = try BottleStore.default().load(bottle)
            let names = BottleSnapshot(bottle: b).list()
            if names.isEmpty {
                print("No snapshots for '\(bottle)'.")
            } else {
                names.forEach { print($0) }
            }
        }
    }

    struct Restore: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Restore a bottle's config and game .ini files from a snapshot.")
        @Argument var bottle: String
        @Argument var name: String

        func run() throws {
            let b = try BottleStore.default().load(bottle)
            try? runner(forBottle: bottle).shutdown()
            let restored = try BottleSnapshot(bottle: b).restore(named: name)
            print("Restored snapshot '\(name)' for '\(bottle)': \(restored.joined(separator: ", ")).")
        }
    }
}

struct DisplayCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "display",
        abstract: "Configure Wine display resolution (unlocks 1920x1080 on Retina MacBook Air panels).",
        subcommands: [Status.self, Set.self]
    )

    struct Status: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show whether 1920x1080 is offered in a bottle.")
        @Argument var bottle: String

        func run() throws {
            let b = try BottleStore.default().load(bottle)
            let s = DisplayMode.state(for: b)
            print("panel:          \(s.logicalWidth)x\(s.logicalHeight) @\(Int(s.backingScale))x")
            print("RetinaMode:     \(s.retinaMode.map { $0 ? "Y" : "N" } ?? "unset")")
            print("EmulateModeset: \(s.emulateModeset.map { $0 ? "Y" : "N" } ?? "unset")")
            print("Wine desktop:   \(s.wineDesktopWidth)x\(s.wineDesktopHeight)")
            print("1920x1080 mode: \(s.offers1080p ? "OFFERED" : "NOT offered (run: bridge display set \(bottle) 1080p)")")
        }
    }

    struct Set: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Apply a display preset ('1080p' or 'default').")
        @Argument var bottle: String
        @Argument(help: "1080p or default") var preset: String

        func run() throws {
            guard let mode = DisplayMode.Preset(rawValue: preset.lowercased()) else {
                throw ValidationError("Unknown preset '\(preset)'. Use '1080p' or 'default'.")
            }
            let r = try runner(forBottle: bottle)
            try DisplayMode.apply(mode, to: r)
            let s = DisplayMode.state(for: r.bottle)
            print("Display preset '\(mode.rawValue)' applied to '\(bottle)' (1920x1080 offered: \(s.offers1080p ? "YES" : "NO")).")
            if mode == .fullHD {
                print("Tip: in-game, pick Exclusive Fullscreen 1920x1080 (NOT Borderless Desktop, which renders at \(s.wineDesktopWidth)x\(s.wineDesktopHeight)).")
            }
        }
    }
}

struct GameModeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "gamemode",
        abstract: "Manage macOS Game Mode `.app` launcher bundles (requires 'core' or 'tuned' engine).",
        subcommands: [Status.self, Add.self, Remove.self]
    )

    struct Status: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show macOS Game Mode status and configured executables.")
        @Argument var bottle: String?

        func run() throws {
            print("system: \(GameModeBundle.systemStatus() ?? "gamepolicyctl unavailable")")
            if let bottle {
                let b = try BottleStore.default().load(bottle)
                let installer = GraphicsInstaller.default()
                let engine = try? installer.engine(
                    for: b.config.graphics, base: try installer.baseEngine(for: b.config.engine))
                let hook = engine?.supportsGameModeExec ?? false
                print("bottle: \(b.name) (engine: \(b.config.engine.rawValue), hook: \(hook ? "yes" : "no"))")
                if b.config.gameModeExecutables.isEmpty {
                    print("executables: none")
                } else {
                    for exe in b.config.gameModeExecutables {
                        let installed = engine.map { GameModeBundle(engine: $0, executable: exe).isInstalled } ?? false
                        print("  - \(exe) (bundle: \(installed ? "installed" : "missing"))")
                    }
                }
            }
        }
    }

    struct Add: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Create a Game Mode bundle for a game executable and register it in a bottle.")
        @Argument var bottle: String
        @Argument(help: "Exact window-owning exe name, e.g. Palworld-Win64-Shipping.exe") var executable: String

        func run() throws {
            let store = BottleStore.default()
            var target = try store.load(bottle)
            let installer = GraphicsInstaller.default()
            let base = try installer.baseEngine(for: target.config.engine)
            let engine = try installer.install(target.config.graphics, base: base)
            let bundle = GameModeBundle(engine: engine, executable: executable)
            let appURL = try bundle.install()
            if !target.config.gameModeExecutables.contains(where: { $0.caseInsensitiveCompare(executable) == .orderedSame }) {
                target.config.gameModeExecutables.append(executable)
                try store.save(target)
            }
            print("Installed Game Mode bundle: \(appURL.path)")
            print("Registered '\(executable)' in bottle '\(bottle)' (WINE_GAME_MODE active on next launch).")
        }
    }

    struct Remove: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Unregister an executable from Game Mode in a bottle.")
        @Argument var bottle: String
        @Argument var executable: String

        func run() throws {
            let store = BottleStore.default()
            var target = try store.load(bottle)
            target.config.gameModeExecutables.removeAll { $0.caseInsensitiveCompare(executable) == .orderedSame }
            try store.save(target)
            if let r = try? runner(forBottle: bottle) {
                try? GameModeBundle(engine: r.engine, executable: executable).remove()
            }
            print("Removed '\(executable)' from Game Mode in '\(bottle)'.")
        }
    }
}

struct MKSSCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mkss",
        abstract: "Tune a game for the highest, steadiest frame rate on this Mac.",
        subcommands: [List.self, Apply.self, Restore.self, Play.self, Status.self]
    )

    static func profile(_ id: String) throws -> GameProfile {
        guard let profile = GameProfile.named(id) else {
            throw ValidationError("No MKSS profile for '\(id)'. See: bridge mkss list")
        }
        return profile
    }

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Games MKSS has a profile for.")
        func run() {
            for p in GameProfile.all {
                let tag = p.isMeasured ? "measured" : "experimental"
                print("\(p.id)\t\(p.backend.rawValue)\t[\(tag)]\t\(p.title)")
                for v in p.variants {
                    let mfx = v.metalFX ? "+metalfx" : ""
                    print("  variant \(v.id)\t(\(v.backend.rawValue)\(mfx) \(v.launchArguments.joined(separator: " "))) : \(v.summary)")
                }
            }
        }
    }

    struct Apply: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Apply a game's profile. Run again after Steam updates or verifies the game.",
            discussion: "Switching the bottle's graphics backend closes Steam and every game in the bottle.")
        @Argument var bottle: String
        @Argument(help: "Profile name from 'bridge mkss list'.") var game: String
        @Option(help: "Named variant (e.g. dx11-dxmt, dx12-d3dmetal).") var variant: String?
        @Flag(help: "Allow applying unmeasured experimental profiles.") var experimental = false

        func run() throws {
            let profile = try MKSSCommand.profile(game)
            if !profile.isMeasured, !experimental {
                throw MKSS.MKSSError.experimentalProfileRequired(profile.id)
            }
            let selectedVariant: GameVariant?
            if let variant {
                guard let v = profile.variant(named: variant) else {
                    throw MKSS.MKSSError.unknownVariant(
                        game: profile.id, variant: variant, available: profile.variants.map(\.id))
                }
                selectedVariant = v
            } else {
                selectedVariant = profile.variants.first
            }

            let targetBackend = selectedVariant?.backend ?? profile.backend
            let store = BottleStore.default()
            if try store.load(bottle).config.graphics != targetBackend {
                print("Switching '\(bottle)' to \(targetBackend.rawValue) (closes Steam and games in it) ...")
                try switchGraphics(of: bottle, to: targetBackend)
            }
            if let selectedVariant, selectedVariant.metalFX {
                var loaded = try store.load(bottle)
                if !loaded.config.metalFX {
                    loaded.config.metalFX = true
                    try GraphicsInstaller.validateMetalFX(for: loaded.config)
                    try store.save(loaded)
                    let r = try runner(forBottle: bottle)
                    try GraphicsInstaller.default().ensureNGXInstalled(in: loaded, engine: r.engine)
                    print("- Enabled MetalFX (DLSS translation) on '\(bottle)'")
                }
            }
            let currentBottle = try store.load(bottle)
            let changes = try MKSS(bottle: currentBottle).apply(
                profile, variantID: selectedVariant?.id, allowExperimental: experimental)
            changes.forEach { print("- \($0)") }
            if profile.recommends1080pDisplay, !DisplayMode.state(for: currentBottle).offers1080p {
                print("Note: 1920x1080 is not unlocked yet on this bottle. Run: bridge display set \(bottle) 1080p")
            }
            if let selectedVariant, !selectedVariant.launchArguments.isEmpty {
                print("Launch args for variant '\(selectedVariant.id)': \(selectedVariant.launchArguments.joined(separator: " "))")
                print("Launch directly with: bridge mkss play \(bottle) \(profile.id) --variant \(selectedVariant.id)\(profile.isMeasured ? "" : " --experimental")")
            } else {
                print(changes.isEmpty ? "\(profile.title) is already tuned." : "Done. Start the game from Steam.")
            }
        }
    }

    struct Restore: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Restore backed-up game executables and .ini files.")
        @Argument var bottle: String
        @Argument var game: String

        func run() throws {
            let profile = try MKSSCommand.profile(game)
            let b = try BottleStore.default().load(bottle)
            let restored = try MKSS(bottle: b).restore(profile)
            if restored.isEmpty {
                print("No Bridge backups found for \(profile.title).")
            } else {
                restored.forEach { print("- \($0)") }
            }
        }
    }

    struct Play: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Launch a game with its MKSS variant backend, launch args, and per-game environment.")
        @Argument var bottle: String
        @Argument var game: String
        @Option(help: "Variant ID from 'bridge mkss list'.") var variant: String?
        @Flag(help: "Launch via Steam (-applaunch <appid>) instead of directly running the shipping executable.")
        var steam = false
        @Flag(help: "Allow launching unmeasured experimental profiles.") var experimental = false

        func run() throws {
            let profile = try MKSSCommand.profile(game)
            if !profile.isMeasured, !experimental {
                throw MKSS.MKSSError.experimentalProfileRequired(profile.id)
            }
            let selectedVariant: GameVariant?
            if let variant {
                guard let v = profile.variant(named: variant) else {
                    throw MKSS.MKSSError.unknownVariant(
                        game: profile.id, variant: variant, available: profile.variants.map(\.id))
                }
                selectedVariant = v
            } else {
                selectedVariant = profile.variants.first
            }

            let targetBackend = selectedVariant?.backend ?? profile.backend
            let store = BottleStore.default()
            if try store.load(bottle).config.graphics != targetBackend {
                print("Switching '\(bottle)' to \(targetBackend.rawValue) ...")
                try switchGraphics(of: bottle, to: targetBackend)
            }
            let loaded = try store.load(bottle)
            let mkss = MKSS(bottle: loaded)
            let extraEnv = mkss.launchEnvironment(for: profile, variant: selectedVariant)
            let args = selectedVariant?.launchArguments ?? []
            let r = try runner(forBottle: bottle)

            if steam {
                print("Launching \(profile.title) via Steam (-silent -nofriendsui -applaunch \(profile.steamAppID) \(args.joined(separator: " "))) ...")
                let steamArgs = ["-applaunch", "\(profile.steamAppID)"] + args
                let status = try Steam(runner: r).launch(
                    extraArguments: steamArgs,
                    extraEnvironment: extraEnv,
                    autoQuitWhenGameExits: true,
                    onCoolSessionChanges: { changes in
                        changes.forEach { print("Cool session: \($0.summary)") }
                    })
                if status != 0 { throw ExitCode(status) }
            } else {
                let exeURL = mkss.gameFolder(profile).appendingPathComponent(profile.processExecutable)
                guard FileManager.default.fileExists(atPath: exeURL.path) else {
                    throw MKSS.MKSSError.gameNotInstalled(profile.title, mkss.gameFolder(profile))
                }
                let log = loaded.logs.appendingPathComponent("\(profile.id).log")
                print("Launching \(profile.processExecutableName) (\(selectedVariant?.id ?? "default")). Log: \(log.path)")
                let status = try r.run(
                    [exeURL.path] + args,
                    extraEnvironment: extraEnv,
                    workingDirectory: exeURL.deletingLastPathComponent(),
                    logFile: log)
                if status != 0 { throw ExitCode(status) }
            }
        }
    }

    struct Status: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show which profiles are applied in a bottle.")
        @Argument var bottle: String

        func run() throws {
            let bottle = try BottleStore.default().load(bottle)
            let mkss = MKSS(bottle: bottle)
            for p in GameProfile.all {
                let exe = mkss.gameFolder(p).appendingPathComponent(p.executable)
                guard FileManager.default.fileExists(atPath: exe.path) else { continue }
                let fix: String
                switch mkss.patchState(p) {
                case .patched?: fix = "fixed"
                case .original?: fix = "NOT fixed (run: bridge mkss apply \(bottle.name) \(p.id))"
                case .unknown?: fix = "unsupported game version"
                case nil: fix = "none needed"
                }
                let backend = bottle.config.graphics == p.backend ? "ok" : "wants \(p.backend.rawValue)"
                print("\(p.id): backend \(bottle.config.graphics.rawValue) (\(backend)), game fix: \(fix)")
            }
        }
    }
}

struct BenchCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "bench",
        abstract: "Measure sustained FPS, 1% low, frame hitches, thermal pressure, and swap (no sudo).",
        subcommands: [Setup.self, RunBench.self],
        defaultSubcommand: RunBench.self
    )

    struct Setup: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Enable or disable Metal HUD frame logging (MTL_HUD_ENABLED + MTL_HUD_LOG_ENABLED) on a bottle.")
        @Argument var bottle: String
        @Argument(help: "on or off") var state: String

        func run() throws {
            guard state == "on" || state == "off" else { throw ValidationError("Use 'on' or 'off'.") }
            _ = try Bench.configureHUD(bottleName: bottle, enabled: state == "on")
            print("Metal HUD logging \(state) for '\(bottle)'. Restart Steam or the game before benchmarking.")
        }
    }

    struct RunBench: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "run",
            abstract: "Sample a running game and report cold (0-60s) vs sustained (last 5m) metrics.")
        @Argument var bottle: String
        @Option(help: "Executable filename to track, e.g. Palworld-Win64-Shipping.exe.") var exe: String
        @Option(help: "Duration in minutes (default: 15).") var minutes: Double = 15
        @Option(help: "Log file containing metal-HUD lines (default: <bottle>/bridge-logs/steam.log).") var log: String?
        @Option(help: "Optional CSV output path.") var csv: String?

        func run() throws {
            let b = try BottleStore.default().load(bottle)
            let logURL = log.map { URL(fileURLWithPath: $0) }
            let csvURL = csv.map { URL(fileURLWithPath: $0) }
            print("Benchmarking '\(exe)' in bottle '\(bottle)' for \(minutes) min (2s interval) ...")
            let summary = try Bench.run(
                bottle: b,
                exeName: exe,
                durationSeconds: max(2.0, minutes * 60.0),
                logURL: logURL,
                csvURL: csvURL,
                onTick: { tick in
                    let fps = tick.windowFPS.map { String(format: "%.1f", $0) } ?? "-"
                    let gpu = tick.gpuUtilization.map { "\($0)%" } ?? "?"
                    print(String(
                        format: "t=%5.0fs | fps=%@ | gpu=%@ | thermal=%@ | rss=%.0fMB | swap=%.0fMB",
                        tick.elapsedSeconds, fps, gpu, SystemProbe.thermalLabel(tick.thermalPressure),
                        tick.footprintMB, tick.swapMB))
                })
            print("\n=== Benchmark Summary (\(Int(summary.durationSeconds))s, \(summary.totalSamples) samples) ===")
            if let cold = summary.coldFirst60s { print(Bench.format(cold)) }
            if let sustained = summary.sustainedLast5m { print(Bench.format(sustained)) }
            print(Bench.format(summary.overall))
            if let csvURL { print("CSV saved to: \(csvURL.path)") }
        }
    }
}

struct BattleNetCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "battlenet",
        abstract: "Start Blizzard's Battle.net client in a bottle.",
        subcommands: [Launch.self, Play.self]
    )

    struct Launch: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Open Battle.net. Always start it this way: opened any other way its sign-in page stays blank.")
        @Argument var bottle: String

        func run() throws {
            let client = BattleNet(runner: try runner(forBottle: bottle))
            print("Starting Battle.net. Log: \(client.runner.bottle.logs.path)/battlenet.log")
            let status = try client.launch()
            if status != 0 { throw ExitCode(status) }
        }
    }

    struct Play: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Open Battle.net and have it start a game (default: Overwatch).")
        @Argument var bottle: String
        @Option(help: "Battle.net's product code for the game. Overwatch is Pro.")
        var game: String = BattleNet.overwatch

        func run() throws {
            let status = try BattleNet(runner: try runner(forBottle: bottle)).launch(game: game)
            if status != 0 { throw ExitCode(status) }
        }
    }
}

struct PlayCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "play",
        abstract: "Launch a Steam game straight into gameplay (silent Steam, no Store/Library UI, auto-quits Steam after you exit).")
    @Argument var bottle: String
    @Argument(help: "Game profile name (e.g. palworld, skyrimse) or numeric Steam AppID.") var game: String
    @Option(help: "Optional MKSS variant ID to use its launch arguments/environment.") var variant: String?
    @Flag(inversion: .prefixedNo, help: "Use the graphics mode that suits the game.") var autoBackend = true
    @Argument(parsing: .postTerminator, help: "Extra launch arguments passed to the game.") var arguments: [String] = []

    func run() throws {
        var loaded = try BottleStore.default().load(bottle)
        let extra = arguments
        let appID: Int
        var gameArgs: [String]
        var extraEnv: [String: String] = [:]
        let label: String

        let recipeStore = GameRecipeStore.shared
        var matchedRecipe: GameRecipe?

        if let numeric = Int(game) {
            appID = numeric
            matchedRecipe = recipeStore.recipe(forAppID: numeric)
        } else if let recipe = recipeStore.recipe(named: game) {
            matchedRecipe = recipe
            appID = recipe.steamAppID
        } else {
            let profile = try MKSSCommand.profile(game)
            appID = profile.steamAppID
            matchedRecipe = recipeStore.recipe(forAppID: profile.steamAppID)
        }

        let autoAnalysis = SteamLibrary(bottle: loaded, recipeStore: recipeStore).autoAnalysis(forAppID: appID)
        if autoBackend {
            let chosen = variant.flatMap { id in
                GameProfile.all.first { $0.steamAppID == appID }?.variant(named: id)?.backend
            }
            try prepareGraphics(
                of: bottle,
                for: chosen ?? matchedRecipe?.recommendedBackend ?? autoAnalysis?.recommendedBackend,
                game: matchedRecipe?.name ?? "AppID \(appID)")
            loaded = try BottleStore.default().load(bottle)
        }

        let r = try runner(forBottle: bottle)

        if let profile = GameProfile.all.first(where: { $0.steamAppID == appID }) {
            label = profile.title
            let savedPresetVariantID: String? = matchedRecipe.flatMap { recipe in
                guard let presetID = loaded.config.selectedPresets[recipe.id],
                      let preset = recipe.presets.first(where: { $0.id == presetID })
                else { return nil }
                return preset.mkssVariant
            }
            let selectedVariant: GameVariant?
            if let variant {
                guard let v = profile.variant(named: variant) else {
                    throw MKSS.MKSSError.unknownVariant(
                        game: profile.id, variant: variant, available: profile.variants.map(\.id))
                }
                selectedVariant = v
            } else if let savedID = savedPresetVariantID, let v = profile.variant(named: savedID),
                      v.backend == loaded.config.graphics {
                selectedVariant = v
            } else {
                selectedVariant = profile.variants.first { $0.backend == loaded.config.graphics }
                    ?? profile.variants.first
            }
            extraEnv = MKSS(bottle: loaded).launchEnvironment(for: profile, variant: selectedVariant)
            let baseArgs = selectedVariant?.launchArguments ?? matchedRecipe?.launchArguments ?? []
            gameArgs = extra.isEmpty ? baseArgs : extra
        } else if let recipe = matchedRecipe {
            label = recipe.name
            gameArgs = extra.isEmpty ? recipe.launchArguments : extra
        } else {
            gameArgs = extra
            label = "AppID \(appID)"
        }
        if let recipe = matchedRecipe,
           let presetID = loaded.config.selectedPresets[recipe.id],
           let preset = recipe.presets.first(where: { $0.id == presetID }),
           let presetEnv = preset.environment
        {
            extraEnv.merge(presetEnv) { _, new in new }
        }

        if let ac = recipeStore.antiCheat(forAppID: appID), ac.blocksMacOS {
            print("Warning: \(ac.name) uses \(ac.antiCheat): \(ac.note)")
        } else if matchedRecipe == nil, let detectedAC = autoAnalysis?.antiCheat {
            print("Warning: \(detectedAC.name) detected in game files: \(detectedAC.note)")
        }
        // Fixes the game needs to run at all. Safe to repeat, and Steam undoes
        // some of them when it verifies or updates the game.
        if let profile = GameProfile.all.first(where: { $0.steamAppID == appID }), profile.isMeasured {
            do {
                let mkss = MKSS(bottle: loaded)
                let fixes = try (profile.patches.isEmpty ? [] : mkss.apply(profile)) + mkss.applyEveryStart(profile)
                fixes.forEach { print("Applied stability fix: \($0)") }
            } catch {
                print("Could not apply the fix for \(profile.title): \(error)")
            }
        }
        // Ensure required Windows runtimes from either the game recipe or auto-analysis.
        var neededRuntimes: [WindowsRuntime] = []
        if let recipe = matchedRecipe {
            neededRuntimes.append(contentsOf: recipe.requiredRuntimes.compactMap(WindowsRuntime.init(rawValue:)))
        }
        if let autoAnalysis {
            for rt in autoAnalysis.requiredRuntimes where !neededRuntimes.contains(rt) {
                neededRuntimes.append(rt)
            }
            if matchedRecipe == nil, autoAnalysis.recommendMetalFX, !loaded.config.metalFX, loaded.config.autoMetalFX {
                var probe = loaded.config
                probe.metalFX = true
                if (try? GraphicsInstaller.validateMetalFX(for: probe)) != nil {
                    switch loaded.config.graphics {
                    case .d3dmetal: extraEnv["D3DM_ENABLE_METALFX"] = "1"
                    case .dxmt: extraEnv["DXMT_ENABLE_NVEXT"] = "1"
                    case .dxvk, .wined3d: break
                    }
                }
            }
            let metalFXActive = loaded.config.metalFX
                || extraEnv["D3DM_ENABLE_METALFX"] == "1"
                || extraEnv["DXMT_ENABLE_NVEXT"] == "1"
            for fix in AutoOptimizer.applySafeFixes(for: autoAnalysis, in: loaded, metalFXActive: metalFXActive) {
                print("Auto-fix: \(fix)")
            }
            if matchedRecipe == nil {
                print("Auto-detected: \(autoAnalysis.summary)")
            }
        }
        if !neededRuntimes.isEmpty {
            let rtInstaller = RuntimeInstaller(runner: r)
            var newlyInstalled: [String] = []
            for rt in neededRuntimes where (try? rtInstaller.install(rt)) == true {
                newlyInstalled.append(rt.rawValue)
            }
            if !newlyInstalled.isEmpty {
                print("Installed missing runtime(s): \(newlyInstalled.joined(separator: ", "))")
            }
        }

        print("Launching \(label) (Steam -silent -nofriendsui; Steam closes automatically after you exit). Log: \(loaded.logs.path)/steam.log")
        let steamArgs = ["-applaunch", "\(appID)"] + gameArgs
        let status = try HotCorners().paused(if: loaded.config.pauseHotCorners) {
            try Steam(runner: r).launch(
                extraArguments: steamArgs,
                extraEnvironment: extraEnv,
                autoQuitWhenGameExits: true,
                gameName: label,
                onCoolSessionChanges: { changes in
                    changes.forEach { print("Cool session: \($0.summary)") }
                })
        }
        if status != 0 { throw ExitCode(status) }
    }
}

struct SteamCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "steam",
        abstract: "Install, launch, and manage the Windows Steam client in a bottle.",
        subcommands: [Install.self, Launch.self, Quit.self, Throttle.self]
    )

    struct Quit: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Close Steam normally (faster next start than 'bridge kill').")
        @Argument var bottle: String

        func run() throws {
            try Steam(runner: try runner(forBottle: bottle)).quit()
        }
    }

    struct Install: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Download and install Steam into a bottle.")
        @Argument var bottle: String

        func run() throws {
            let steam = Steam(runner: try runner(forBottle: bottle))
            if steam.isInstalled {
                print("Steam is already installed in '\(bottle)'.")
                return
            }
            print("Installing Steam ...")
            try steam.install()
            print("Steam installed. Start it with: bridge steam launch \(bottle)")
        }
    }

    struct Launch: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Start Steam. The first start downloads Steam's own update and takes a few minutes.")
        @Argument var bottle: String
        @Flag(inversion: .prefixedNo, help: "Override Cool Gaming Session for this launch (auto native 1:2 Retina + pause Stage Manager + light Steam flags).")
        var cool: Bool?
        @Argument(parsing: .postTerminator, help: "Extra arguments for Steam.exe.") var arguments: [String] = []

        func run() throws {
            let steam = Steam(runner: try runner(forBottle: bottle))
            let extra = arguments
            print("Starting Steam. Log: \(steam.runner.bottle.logs.path)/steam.log")
            let status = try steam.launch(
                extraArguments: extra,
                coolSession: cool,
                onCoolSessionChanges: { changes in
                    changes.forEach { print("Cool session: \($0.summary)") }
                })
            if status != 0 { throw ExitCode(status) }
        }
    }

    struct Throttle: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Demote (on) or restore (off) ONLY steamwebhelper_real.exe to background QoS during play.")
        @Argument var bottle: String
        @Argument(help: "on or off") var state: String

        func run() throws {
            guard state == "on" || state == "off" else { throw ValidationError("Use 'on' or 'off'.") }
            let b = try BottleStore.default().load(bottle)
            let result = SteamThrottle(bottle: b).setThrottled(state == "on")
            if result.matchedPIDs.isEmpty {
                print("No steamwebhelper processes running in '\(bottle)'.")
            } else {
                let action = state == "on" ? "Demoted to background QoS" : "Restored to normal QoS"
                print("\(action): \(result.updatedPIDs.count)/\(result.matchedPIDs.count) webhelper PID(s) (\(result.updatedPIDs.map(String.init).joined(separator: ", "))). Steam.exe and games untouched.")
            }
        }
    }
}

struct EpicCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "epic",
        abstract: "Download and play Epic Games Store games (uses the open-source legendary client).",
        subcommands: [Setup.self, Login.self, List.self, Install.self, Launch.self]
    )

    static func check(_ status: Int32) throws {
        if status != 0 { throw ExitCode(status) }
    }

    struct Setup: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Install legendary. Needed once.")

        func run() throws {
            let epic = Epic.default()
            if epic.isInstalled {
                print("legendary is already installed.")
                return
            }
            print("Installing legendary ...")
            try epic.setup()
            print("Done. Next: bridge epic login")
        }
    }

    struct Login: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Sign in to your Epic account.")
        func run() throws { try EpicCommand.check(try Epic.default().login()) }
    }

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List the Windows games you own, with their app names.")
        func run() throws { try EpicCommand.check(try Epic.default().list()) }
    }

    struct Install: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Download a game into a bottle.")
        @Argument var bottle: String
        @Argument(help: "App name from 'bridge epic list'.") var app: String

        func run() throws {
            let bottle = try BottleStore.default().load(bottle)
            try EpicCommand.check(try Epic.default().install(app: app, bottle: bottle))
        }
    }

    struct Launch: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Start an installed game.")
        @Argument var bottle: String
        @Argument(help: "App name from 'bridge epic list'.") var app: String

        func run() throws {
            let game = EpicLibrary().installedGames().first { $0.appName == app }
            if let path = game?.installPath {
                let analysis = AutoOptimizer.analyze(path: URL(fileURLWithPath: path))
                try prepareGraphics(of: bottle, for: analysis.recommendedBackend, game: game?.title ?? app)
            }
            let r = try runner(forBottle: bottle)
            r.clearStranded()
            let status = try HotCorners().paused(if: r.bottle.config.pauseHotCorners) {
                try Epic.default().launch(app: app, runner: r)
            }
            try EpicCommand.check(status)
        }
    }
}

struct Run: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Run a Windows program in a bottle.",
        discussion: "Example: bridge run games -- notepad"
    )
    @Argument var bottle: String
    @Argument(parsing: .captureForPassthrough, help: "Program and its arguments.") var program: [String]

    func run() throws {
        let args = program.first == "--" ? Array(program.dropFirst()) : program
        guard !args.isEmpty else { throw ValidationError("No program given.") }
        let status = try runner(forBottle: bottle).run(args)
        if status != 0 { throw ExitCode(status) }
    }
}

struct Kill: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Stop every program running in a bottle.")
    @Argument var bottle: String

    func run() throws {
        try runner(forBottle: bottle).shutdown()
    }
}

struct Hud: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Show or hide Apple's frame-rate overlay in games (takes effect the next time the game starts).")
    @Argument var bottle: String
    @Argument(help: "on or off") var state: String

    func run() throws {
        guard state == "on" || state == "off" else { throw ValidationError("Use 'on' or 'off'.") }
        let store = BottleStore.default()
        var target = try store.load(bottle)
        // MTL_HUD_ENABLED is Apple's switch for the Metal performance overlay.
        target.config.environment["MTL_HUD_ENABLED"] = state == "on" ? "1" : nil
        try store.save(target)
        print("Frame-rate overlay \(state) for '\(bottle)'. Restart Steam or the game to apply.")
    }
}

/// The `bridge` command. Bridge.app contains the same code and runs it when it is
/// started under the name `bridge`, so macOS sees one program and remembers the
/// player's answers about the microphone, folders and network.
public enum BridgeCLI {
    public static func main() {
        BridgeCommand.main()
    }
}

import XCTest
@testable import BridgeCore

final class UpgradeTests: XCTestCase {
    var root: URL!
    var store: BottleStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("bridge-upgrade-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = BottleStore(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - MetalFX & CX_ACTIVE_GRAPHICS_BACKEND

    func testLegacyBottleDecodesMetalFXFalseAndEmptyGameMode() throws {
        let old = Data(#"{"graphics":"d3dmetal","environment":{},"dllOverrides":{}}"#.utf8)
        let config = try JSONDecoder().decode(BottleConfig.self, from: old)
        XCTAssertFalse(config.metalFX)
        XCTAssertEqual(config.gameModeExecutables, [])
        XCTAssertEqual(config.engine, .standard)
    }

    func testActiveGraphicsBackendAndMetalFXEnvEmission() throws {
        let engine = Engine(root: URL(fileURLWithPath: "/nowhere"))

        let d3dmBottle = try store.create("d3dm", config: BottleConfig(graphics: .d3dmetal, metalFX: true))
        let d3dmEnv = WineRunner(engine: engine, bottle: d3dmBottle).environment(base: [:])
        XCTAssertEqual(d3dmEnv["CX_ACTIVE_GRAPHICS_BACKEND"], "d3dmetal")
        XCTAssertEqual(d3dmEnv["D3DM_ENABLE_METALFX"], "1")
        XCTAssertNil(d3dmEnv["DXMT_ENABLE_NVEXT"])

        let dxmtBottle = try store.create("dxmt", config: BottleConfig(graphics: .dxmt, metalFX: true))
        let dxmtEnv = WineRunner(engine: engine, bottle: dxmtBottle).environment(base: [:])
        XCTAssertEqual(dxmtEnv["CX_ACTIVE_GRAPHICS_BACKEND"], "dxmt")
        XCTAssertEqual(dxmtEnv["DXMT_ENABLE_NVEXT"], "1")
        XCTAssertNil(dxmtEnv["D3DM_ENABLE_METALFX"])

        // Bottle environment override must still win over defaults.
        let overrideBottle = try store.create(
            "ov", config: BottleConfig(graphics: .d3dmetal, metalFX: true, environment: ["D3DM_ENABLE_METALFX": "0"]))
        let ovEnv = WineRunner(engine: engine, bottle: overrideBottle).environment(base: [:])
        XCTAssertEqual(ovEnv["D3DM_ENABLE_METALFX"], "0")
    }

    func testMetalFXValidationRules() {
        XCTAssertThrowsError(try GraphicsInstaller.validateMetalFX(for: BottleConfig(graphics: .wined3d, metalFX: true)))
        XCTAssertThrowsError(try GraphicsInstaller.validateMetalFX(for: BottleConfig(graphics: .dxvk, metalFX: true)))
        XCTAssertThrowsError(try GraphicsInstaller.validateMetalFX(for: BottleConfig(graphics: .dxmt, engine: .tuned, metalFX: true)))
        XCTAssertThrowsError(try GraphicsInstaller.validateMetalFX(for: BottleConfig(graphics: .d3dmetal, metalFX: true), macOSMajorVersion: 15))
        XCTAssertNoThrow(try GraphicsInstaller.validateMetalFX(for: BottleConfig(graphics: .d3dmetal, engine: .core, metalFX: true), macOSMajorVersion: 26))
        XCTAssertNoThrow(try GraphicsInstaller.validateMetalFX(for: BottleConfig(graphics: .dxmt, engine: .core, metalFX: true), macOSMajorVersion: 15))
    }

    func testCoreEngineLineIsCrossOverNotTuned() throws {
        let installer = GraphicsInstaller(enginesRoot: root.appendingPathComponent("engines"))
        XCTAssertThrowsError(try installer.baseEngine(for: .core))
        let bin = installer.coreEngineURL.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let wine = bin.appendingPathComponent("wine")
        try Data("#!/bin/sh\n".utf8).write(to: wine)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wine.path)

        let core = try installer.baseEngine(for: .core)
        XCTAssertTrue(installer.isCoreBuild(core))
        XCTAssertTrue(installer.isCrossOverBuild(core))
        XCTAssertFalse(installer.isTunedBuild(core))
    }

    // MARK: - Display 1920x1080 Truth Table

    func testDisplay1080pRuleAllFourCombinationsOnM3Air() {
        // Verified on MacBook Air 15" M3 running 1710x1107 @ 2x.
        XCTAssertFalse(DisplayMode.offers1080p(logicalWidth: 1710, logicalHeight: 1107, backingScale: 2, retinaMode: false, emulateModeset: false))
        XCTAssertFalse(DisplayMode.offers1080p(logicalWidth: 1710, logicalHeight: 1107, backingScale: 2, retinaMode: true, emulateModeset: false))
        XCTAssertFalse(DisplayMode.offers1080p(logicalWidth: 1710, logicalHeight: 1107, backingScale: 2, retinaMode: false, emulateModeset: true))
        XCTAssertTrue(DisplayMode.offers1080p(logicalWidth: 1710, logicalHeight: 1107, backingScale: 2, retinaMode: true, emulateModeset: true))
        // Native 1080p panel needs neither.
        XCTAssertTrue(DisplayMode.offers1080p(logicalWidth: 1920, logicalHeight: 1080, backingScale: 1, retinaMode: false, emulateModeset: false))
    }

    func testUserRegDisplayParsing() {
        let sample = """
        WINE REGISTRY Version 2

        [Software\\\\Wine\\\\Mac Driver] 1700000000
        "RetinaMode"="Y"

        [Software\\\\Wine\\\\X11 Driver] 1700000001
        "EmulateModeset"="Y"
        """
        let parsed = DisplayMode.parseUserReg(sample)
        XCTAssertEqual(parsed.retinaMode, true)
        XCTAssertEqual(parsed.emulateModeset, true)
    }

    // MARK: - Game Mode Bundle & Env

    func testGameModeBundleInstallAndWineEnv() throws {
        let fm = FileManager.default
        let engineRoot = root.appendingPathComponent("core-engine")
        let unixDir = engineRoot.appendingPathComponent("lib/wine/x86_64-unix")
        try fm.createDirectory(at: unixDir, withIntermediateDirectories: true)
        // Copy real /usr/bin/true as a valid Mach-O binary so codesign succeeds cleanly.
        try fm.copyItem(atPath: "/usr/bin/true", toPath: unixDir.appendingPathComponent("wine").path)
        try Data("WINE_GAME_MODE\0WINEMSYNC".utf8).write(to: unixDir.appendingPathComponent("ntdll.so"))

        let engine = Engine(root: engineRoot)
        XCTAssertTrue(engine.supportsGameModeExec)
        XCTAssertTrue(engine.supportsMSync)

        let bundle = GameModeBundle(engine: engine, executable: "Palworld-Win64-Shipping.exe")
        XCTAssertFalse(bundle.isInstalled)
        let appURL = try bundle.install()
        XCTAssertTrue(bundle.isInstalled)

        let plistData = try Data(contentsOf: appURL.appendingPathComponent("Contents/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any])
        XCTAssertEqual(plist["LSSupportsGameMode"] as? Bool, true)
        XCTAssertEqual(plist["LSApplicationCategoryType"] as? String, "public.app-category.action-games")
        XCTAssertEqual(plist["CFBundleExecutable"] as? String, "wine")

        let bottle = try store.create(
            "gm",
            config: BottleConfig(
                graphics: .dxmt,
                engine: .core,
                gameModeExecutables: ["Palworld-Win64-Shipping.exe", "MissingGame.exe"]
            ))
        let env = WineRunner(engine: engine, bottle: bottle).environment(base: [:])
        // Only the installed bundle should appear in WINE_GAME_MODE.
        XCTAssertEqual(env["WINE_GAME_MODE"], "Palworld-Win64-Shipping.exe")
    }

    // MARK: - SteamThrottle Safety

    func testSteamThrottleTargetsOnlyWebHelper() {
        XCTAssertTrue(SteamThrottle.isWebHelperProcess(arguments: [
            "C:\\Program Files (x86)\\Steam\\bin\\cef\\cef.win64\\steamwebhelper_real.exe",
            "--type=renderer",
            "WINEPREFIX=/tmp/steam",
        ]))
        XCTAssertFalse(SteamThrottle.isWebHelperProcess(arguments: [
            "C:\\Program Files (x86)\\Steam\\Steam.exe",
            "WINEPREFIX=/tmp/steam",
        ]))
        XCTAssertFalse(SteamThrottle.isWebHelperProcess(arguments: [
            "/engines/cxwine-11.0/bin/wineserver",
            "WINEPREFIX=/tmp/steam",
        ]))
        XCTAssertFalse(SteamThrottle.isWebHelperProcess(arguments: [
            "C:\\Program Files (x86)\\Steam\\steamapps\\common\\Palworld\\Pal\\Binaries\\Win64\\Palworld-Win64-Shipping.exe",
            "-dx11",
        ]))
    }

    // MARK: - MKSS v2 (AppData, Symlink Users, BOM, Struct Values, Experimental Guard, Restore)

    func testMKSSExperimentalGuardAndLocalAppDataSymlink() throws {
        let fm = FileManager.default
        let bottle = try store.create("pal", config: BottleConfig(graphics: .dxmt, engine: .core))
        let mkss = MKSS(bottle: bottle)

        // Create Palworld install folder + exe
        let gameDir = mkss.gameFolder(.palworld)
        try fm.createDirectory(at: gameDir, withIntermediateDirectories: true)
        try Data("MZ".utf8).write(to: gameDir.appendingPathComponent("Palworld.exe"))

        // Create stale user + real user + crossover symlink pointing to real user
        let users = bottle.driveC.appendingPathComponent("users")
        let staleCfg = users.appendingPathComponent("crossover.fresh-profile/AppData/Local/Pal/Saved/Config/Windows")
        let realCfg = users.appendingPathComponent("player/AppData/Local/Pal/Saved/Config/Windows")
        try fm.createDirectory(at: staleCfg, withIntermediateDirectories: true)
        try fm.createDirectory(at: realCfg, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: users.appendingPathComponent("crossover"), withDestinationURL: users.appendingPathComponent("player"))
        try "[SystemSettings]\r\n".write(to: realCfg.appendingPathComponent("Engine.ini"), atomically: true, encoding: .isoLatin1)

        // Edits real user's Engine.ini (not stale fresh-profile) and makes backup.
        let changes = try mkss.apply(.palworld, variantID: "dx11-dxmt-lowfog", allowExperimental: false)
        XCTAssertEqual(changes.count, 1)
        let edited = try String(contentsOf: realCfg.appendingPathComponent("Engine.ini"), encoding: .isoLatin1)
        XCTAssertTrue(edited.contains("r.VolumetricFog=0"))
        XCTAssertTrue(edited.contains("r.VolumetricCloud=0"))
        XCTAssertTrue(fm.fileExists(atPath: realCfg.appendingPathComponent("Engine.ini.bridge-backup").path))

        // Restore brings back original Engine.ini cleanly.
        let restored = try mkss.restore(.palworld)
        XCTAssertFalse(restored.isEmpty)
        XCTAssertEqual(try String(contentsOf: realCfg.appendingPathComponent("Engine.ini"), encoding: .isoLatin1), "[SystemSettings]\r\n")
    }

    func testUnmeasuredProfileNeedsExperimentalFlag() throws {
        let bottle = try store.create("guard", config: BottleConfig(graphics: .dxmt))
        let profile = GameProfile(
            id: "unmeasured", title: "Unmeasured", steamAppID: 1, installFolder: "Unmeasured",
            executable: "Game.exe", isMeasured: false, backend: .dxmt)
        XCTAssertThrowsError(try MKSS(bottle: bottle).apply(profile)) { error in
            guard case MKSS.MKSSError.experimentalProfileRequired("unmeasured") = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testMKSSRefusesUTF16BOMAndStructValuesAndTunedOnlyKeys() throws {
        let fm = FileManager.default
        let bottle = try store.create("safe", config: BottleConfig(graphics: .dxmt, engine: .standard))
        let mkss = MKSS(bottle: bottle)
        let gameDir = mkss.gameFolder(.palworld)
        try fm.createDirectory(at: gameDir, withIntermediateDirectories: true)
        try Data("MZ".utf8).write(to: gameDir.appendingPathComponent("Palworld.exe"))

        // UTF-16 LE BOM refusal
        let cfg = bottle.driveC.appendingPathComponent("users/u/AppData/Local/Pal/Saved/Config/Windows")
        try fm.createDirectory(at: cfg, withIntermediateDirectories: true)
        try Data([0xFF, 0xFE, 0x5B, 0x00]).write(to: cfg.appendingPathComponent("Engine.ini"))
        XCTAssertThrowsError(try mkss.apply(.palworld, variantID: "dx11-dxmt-lowfog", allowExperimental: true))

        // Struct value refusal
        let badStruct = GameProfile(
            id: "badstruct", title: "Bad", steamAppID: 1, installFolder: "Palworld", executable: "Palworld.exe",
            backend: .dxmt,
            iniEdits: [IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "PalWorldSettings.ini",
                               section: "/Script/Pal.PalGameWorldSettings", key: "OptionSettings", value: "(Difficulty=None)")])
        XCTAssertThrowsError(try mkss.apply(badStruct))

        // Tuned-only DXMT key refusal on standard engine
        let badDXMT = GameProfile(
            id: "baddxmt", title: "BadDXMT", steamAppID: 2, installFolder: "Palworld", executable: "Palworld.exe",
            backend: .dxmt, dxmtSettings: [("dxgi.presentPacing", "3")])
        XCTAssertThrowsError(try mkss.apply(badDXMT))
    }

    func testMKSSSpatialVariantWritesManagedDXMTConfAndLaunchEnv() throws {
        let fm = FileManager.default
        let bottle = try store.create("spatial", config: BottleConfig(graphics: .dxmt, engine: .core))
        let mkss = MKSS(bottle: bottle)
        let gameDir = mkss.gameFolder(.palworld)
        try fm.createDirectory(at: gameDir, withIntermediateDirectories: true)
        try Data("MZ".utf8).write(to: gameDir.appendingPathComponent("Palworld.exe"))

        let changes = try mkss.apply(.palworld, variantID: "dx11-dxmt-spatial", allowExperimental: true)
        XCTAssertEqual(changes.count, 1)
        let conf = mkss.managedDXMTConfigURL(for: .palworld)
        let text = try String(contentsOf: conf, encoding: .utf8)
        XCTAssertTrue(text.contains("[Palworld-Win64-Shipping.exe]"))
        XCTAssertTrue(text.contains("d3d11.metalSpatialUpscaleFactor = 1.5"))

        let env = mkss.launchEnvironment(for: .palworld, variant: GameProfile.palworld.variant(named: "dx11-dxmt-spatial"))
        XCTAssertEqual(env["DXMT_METALFX_SPATIAL_SWAPCHAIN"], "1")
        XCTAssertTrue(env["DXMT_CONFIG_FILE"]?.hasPrefix("Z:") == true)
    }

    // MARK: - Telemetry & Bench HUD Parsing

    func testHUDLineAndFrameStatsSingleAndDoubledSamples() throws {
        let singleLines = [
            "2026-12-24 22:00:00.000 wine[1234:1] metal-HUD: 100, 0, 4200, 16.6, 11.2, 16.7, 11.4",
            "2026-12-24 22:00:01.000 wine[1234:1] metal-HUD: 160, 0, 4210, 16.5, 11.0, 16.8, 11.5, 55.0, 14.0",
        ].compactMap(HUDLine.init)
        XCTAssertEqual(singleLines.count, 2)
        XCTAssertEqual(singleLines[0].pid, 1234)
        let stats = try XCTUnwrap(FrameStats(singleLines))
        XCTAssertEqual(stats.renderedFPS, 60.0, accuracy: 0.1)
        XCTAssertEqual(stats.medianGPU, 11.5, accuracy: 0.01)
        XCTAssertEqual(stats.hitchesPerMinute, 60.0, accuracy: 0.5)

        // Doubled samples (sum of intervals ~ 2s over 1s wall clock -> copies == 2)
        var doubledPairs: [String] = []
        for i in 0..<120 {
            let ms = (i == 0 || i == 1) ? "60.0" : "16.67"
            doubledPairs.append("\(ms), 10.0")
        }
        let doubledLines = [
            "2026-12-24 22:00:00.000 wine[1234:1] metal-HUD: 100, 0, 4200, 16.67, 10.0",
            "2026-12-24 22:00:01.000 wine[1234:1] metal-HUD: 160, 0, 4200, \(doubledPairs.joined(separator: ", "))",
        ].compactMap(HUDLine.init)
        let doubledStats = try XCTUnwrap(FrameStats(doubledLines))
        XCTAssertEqual(doubledStats.renderedFPS, 60.0, accuracy: 0.1)
        // Two 60ms entries divided by copies=2 equals 1 hitch/sec = 60/min.
        XCTAssertEqual(doubledStats.hitchesPerMinute, 60.0, accuracy: 0.5)

        // Missing data must yield nil (never 0 fps).
        XCTAssertNil(FrameStats([]))
        XCTAssertNil(FrameStats([singleLines[0]]))
    }

    func testIORegGPUUtilizationParsing() {
        let sample = #"    "PerformanceStatistics" = {"Device Utilization %"=78,"Tiler Utilization %"=30}"#
        XCTAssertEqual(SystemProbe.parseGPUUtilization(from: sample), 78)
        XCTAssertNil(SystemProbe.parseGPUUtilization(from: "no stats"))
    }

    // MARK: - Bridge v3 (LOD Bias, Direct Scanout, Mouselook, ARM64+FEX, Snapshots, Auto-Throttle)

    func testV3MetalFXLodBiasDirectScanoutAndMouselookEnv() throws {
        let fm = FileManager.default
        let engineRoot = root.appendingPathComponent("direct-engine")
        let unixDir = engineRoot.appendingPathComponent("lib/wine/x86_64-unix")
        try fm.createDirectory(at: unixDir, withIntermediateDirectories: true)
        try Data("WINEMSYNC\0WINE_GAME_MODE".utf8).write(to: unixDir.appendingPathComponent("ntdll.so"))
        try Data("WINEMAC_DIRECT_SCANOUT\0WINEMAC_MOUSELOOK".utf8).write(to: unixDir.appendingPathComponent("winemac.so"))

        let engine = Engine(root: engineRoot)
        XCTAssertTrue(engine.supportsDirectScanout)
        XCTAssertTrue(engine.supportsMouselook)

        let bottle = try store.create(
            "v3",
            config: BottleConfig(
                graphics: .d3dmetal,
                engine: .direct,
                metalFX: true,
                metalFXLodBias: -0.5,
                directScanout: true,
                mouselookExecutables: ["Palworld-Win64-Shipping.exe"]
            ))
        let env = WineRunner(engine: engine, bottle: bottle).environment(base: [:])
        XCTAssertEqual(env["D3DM_ENABLE_METALFX"], "1")
        XCTAssertEqual(env["D3DM_LOD_BIAS"], "-0.50")
        XCTAssertEqual(env["WINEMAC_DIRECT_SCANOUT"], "1")
        XCTAssertEqual(env["WINEMAC_MOUSELOOK"], "Palworld-Win64-Shipping.exe")
        XCTAssertEqual(env["WINEMAC_INPUT_VARIANT"], "precise")
    }

    func testV3ARM64EngineIsolationAndFEXEnv() throws {
        let fm = FileManager.default
        let installer = GraphicsInstaller(enginesRoot: root.appendingPathComponent("engines"))
        let armRoot = installer.arm64EngineURL
        try fm.createDirectory(at: armRoot.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try fm.createDirectory(at: armRoot.appendingPathComponent("lib/wine/aarch64-unix"), withIntermediateDirectories: true)
        let wine = armRoot.appendingPathComponent("bin/wine")
        try Data("#!/bin/sh\n".utf8).write(to: wine)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wine.path)
        try Data("WINEMSYNC".utf8).write(to: armRoot.appendingPathComponent("lib/wine/aarch64-unix/ntdll.so"))

        let armEngine = try installer.baseEngine(for: .arm64)
        XCTAssertTrue(armEngine.isARM64Native)
        XCTAssertEqual(installer.family(of: .dxmt, base: armEngine), "arm64")
        XCTAssertEqual(installer.family(of: .d3dmetal, base: armEngine), "arm64")
        // DXMT returns base untouched (preserves notarized Mach9 seal); D3DMetal rejected on macOS 26.
        XCTAssertEqual(try installer.engine(for: .dxmt, base: armEngine, macOSMajorVersion: 26), armEngine)
        XCTAssertThrowsError(try installer.engine(for: .d3dmetal, base: armEngine, macOSMajorVersion: 26))
        XCTAssertThrowsError(try GraphicsInstaller.validateMetalFX(for: BottleConfig(graphics: .dxmt, engine: .arm64, metalFX: true)))

        let bottle = try store.create("fex", config: BottleConfig(graphics: .dxmt, engine: .arm64))
        let env = WineRunner(engine: armEngine, bottle: bottle).environment(base: [:])
        XCTAssertNil(env["ROSETTA_ADVERTISE_AVX"])
        XCTAssertEqual(env["FEX_HARDWARE_TSO_STAY_ON"], "1")
    }

    func testV3SnapshotSaveListAndRestore() throws {
        let fm = FileManager.default
        var bottle = try store.create("snap", config: BottleConfig(graphics: .d3dmetal, engine: .core, metalFX: true))
        try "REG-GOLDEN\n".write(to: bottle.url.appendingPathComponent("user.reg"), atomically: true, encoding: .utf8)
        let palCfg = bottle.driveC.appendingPathComponent("users/crossover/AppData/Local/Pal/Saved/Config/Windows")
        try fm.createDirectory(at: palCfg, withIntermediateDirectories: true)
        try "[SystemSettings]\nr.VolumetricFog=0\n".write(
            to: palCfg.appendingPathComponent("Engine.ini"), atomically: true, encoding: .utf8)

        let snap = BottleSnapshot(bottle: bottle, backupsRoot: root.appendingPathComponent("snaps"))
        try snap.save(named: "golden")
        XCTAssertEqual(snap.list(), ["golden"])

        // Mutate bottle.json, user.reg, and Engine.ini
        bottle.config.graphics = .dxmt
        try store.save(bottle)
        try "REG-MODIFIED\n".write(to: bottle.url.appendingPathComponent("user.reg"), atomically: true, encoding: .utf8)
        try "BROKEN\n".write(to: palCfg.appendingPathComponent("Engine.ini"), atomically: true, encoding: .utf8)

        // Restore golden snapshot
        let restored = try snap.restore(named: "golden")
        XCTAssertFalse(restored.isEmpty)
        XCTAssertEqual(try store.load("snap").config.graphics, .d3dmetal)
        XCTAssertEqual(try String(contentsOf: bottle.url.appendingPathComponent("user.reg"), encoding: .utf8), "REG-GOLDEN\n")
        XCTAssertTrue(try String(contentsOf: palCfg.appendingPathComponent("Engine.ini"), encoding: .utf8).contains("r.VolumetricFog=0"))
    }

    func testV3SteamThrottleDetectsGamesOnly() {
        XCTAssertTrue(SteamThrottle.isGameProcess(arguments: [
            "C:\\Program Files (x86)\\Steam\\steamapps\\common\\Palworld\\Pal\\Binaries\\Win64\\Palworld-Win64-Shipping.exe",
            "-dx12",
        ]))
        XCTAssertFalse(SteamThrottle.isGameProcess(arguments: ["C:\\Program Files (x86)\\Steam\\Steam.exe"]))
        XCTAssertFalse(SteamThrottle.isGameProcess(arguments: ["C:\\Program Files (x86)\\Steam\\bin\\cef\\cef.win64\\steamwebhelper_real.exe"]))
        XCTAssertFalse(SteamThrottle.isGameProcess(arguments: ["/engines/cxwine/bin/wineserver"]))
        for helper in [
            ".\\bin\\gldriverquery64.exe", ".\\bin\\vulkandriverquery.exe",
            "C:\\Program Files (x86)\\Steam\\bin\\x64launcher.exe",
            "/Users/me/Library/Application Support/Bridge/Engines/cxwine-11.0/lib/wine/x86_64-windows/winedbg.exe",
        ] {
            XCTAssertFalse(SteamThrottle.isGameProcess(arguments: [helper]), helper)
        }
        for game in [
            "C:\\Program Files (x86)\\Steam\\steamapps\\common\\Some Game\\bin\\game.exe",
            "D:\\SteamLibrary\\steamapps\\common\\Other\\other.exe", "Z:\\Users\\me\\Games\\old\\game.exe",
        ] {
            XCTAssertTrue(SteamThrottle.isGameProcess(arguments: [game]), game)
        }
    }

    func testV3PalworldPresetsExist() {
        for id in ["dx12-max-smooth", "dx12-sharp-60", "dx12-cool-shadows", "dx12-cool-sharp", "dx12-smooth-pretty", "dx12-sharp-maxfps", "dx12-pretty-fast", "dx12-fsr-framegen", "dx12-thermal60"] {
            XCTAssertNotNil(GameProfile.palworld.variant(named: id), "Missing preset \(id)")
        }
    }

    func testCoolSessionRulesAndSteamArgsAndEpicWebHelper() throws {
        // Legacy bottle decodes coolSession == false.
        let old = Data(#"{"graphics":"d3dmetal","environment":{},"dllOverrides":{}}"#.utf8)
        XCTAssertFalse(try JSONDecoder().decode(BottleConfig.self, from: old).coolSession)

        // Scaled Retina 1710x1107 @ 3420x2214 switches down to native 1440x932 @ 2880x1864.
        XCTAssertTrue(CoolSession.shouldSwitchToNativeRetina(
            currentLogicalWidth: 1710, currentPixelWidth: 3420,
            nativeLogicalWidth: 1440, nativePixelWidth: 2880))
        // Already native 1440x932 does not switch.
        XCTAssertFalse(CoolSession.shouldSwitchToNativeRetina(
            currentLogicalWidth: 1440, currentPixelWidth: 2880,
            nativeLogicalWidth: 1440, nativePixelWidth: 2880))
        // Smaller than native (e.g. 1280x828 @ 2560x1656) does not upscale.
        XCTAssertFalse(CoolSession.shouldSwitchToNativeRetina(
            currentLogicalWidth: 1280, currentPixelWidth: 2560,
            nativeLogicalWidth: 1440, nativePixelWidth: 2880))

        // Interactive Steam cool launch adds -nofriendsui only (keeps Library visible).
        let interactive = Steam.resolvedLaunchArguments(extraArguments: [], coolSession: true)
        XCTAssertEqual(interactive, ["-nofriendsui"])

        // Direct -applaunch ALWAYS adds -silent and -nofriendsui (even with coolSession off)
        // so Steam skips heavy Store/Library UI without touching display scaling.
        let direct = Steam.resolvedLaunchArguments(extraArguments: ["-applaunch", "1623730", "-dx12"], coolSession: false)
        XCTAssertTrue(direct.contains("-silent"))
        XCTAssertTrue(direct.contains("-nofriendsui"))
        XCTAssertTrue(direct.contains("-applaunch"))

        // Interactive Steam launch with coolSession off leaves args untouched.
        XCTAssertEqual(Steam.resolvedLaunchArguments(extraArguments: [], coolSession: false), [])

        // SteamThrottle also demotes EpicWebHelper.exe and never counts it as a game.
        let epicArgs = ["C:/Program Files (x86)/Steam/steamapps/common/Palworld/Engine/Binaries/Win64/EpicWebHelper.exe", "--type=renderer"]
        XCTAssertTrue(SteamThrottle.isWebHelperProcess(arguments: epicArgs))
        XCTAssertFalse(SteamThrottle.isGameProcess(arguments: epicArgs))
    }

    func testSteamLibraryParsesManifestsFiltersRuntimesAndFindsArtwork() throws {
        let fm = FileManager.default
        let bottle = try store.create("lib", config: BottleConfig(graphics: .d3dmetal, engine: .direct, metalFX: true))
        let steamApps = bottle.driveC.appendingPathComponent("Program Files (x86)/Steam/steamapps")
        let artDir = bottle.driveC.appendingPathComponent("Program Files (x86)/Steam/appcache/librarycache/1623730/abcd")
        try fm.createDirectory(at: steamApps, withIntermediateDirectories: true)
        try fm.createDirectory(at: artDir, withIntermediateDirectories: true)

        let palManifest = """
        "AppState"
        {
            "appid"        "1623730"
            "name"         "Palworld"
            "LastPlayed"   "1798284500"
            "SizeOnDisk"   "42348640700"
        }
        """
        let redistManifest = """
        "AppState"
        {
            "appid"        "228980"
            "name"         "Steamworks Common Redistributables"
            "LastPlayed"   "0"
            "SizeOnDisk"   "128713194"
        }
        """
        try palManifest.write(to: steamApps.appendingPathComponent("appmanifest_1623730.acf"), atomically: true, encoding: .utf8)
        try redistManifest.write(to: steamApps.appendingPathComponent("appmanifest_228980.acf"), atomically: true, encoding: .utf8)
        try Data([0xFF, 0xD8]).write(to: artDir.appendingPathComponent("library_header.jpg"))
        try Data([0xFF, 0xD8]).write(to: artDir.appendingPathComponent("library_capsule.jpg"))

        let library = SteamLibrary(bottle: bottle)
        let installed = library.installedGames()
        XCTAssertEqual(installed.count, 1)
        XCTAssertEqual(installed[0].appID, 1623730)
        XCTAssertEqual(installed[0].name, "Palworld")
        XCTAssertEqual(installed[0].formattedSize, "42.3 GB")
        XCTAssertEqual(installed[0].profileID, "palworld")
        XCTAssertNotNil(installed[0].headerImageURL)
        XCTAssertNotNil(installed[0].capsuleImageURL)

        let uninstalled = library.uninstalledSuggestedGames(excluding: installed)
        XCTAssertTrue(uninstalled.contains(where: { $0.appID == 489830 && !$0.isInstalled }))
        XCTAssertFalse(uninstalled.contains(where: { $0.appID == 1623730 }))
    }

    // MARK: - Open-Source Phase 1 & 2 (JSON Recipes, Anti-Cheat, Runtimes, Engine Bootstrap)

    func testGameRecipeStoreLoadsBundledRecipesAntiCheatAndUserOverrides() throws {
        let fm = FileManager.default
        let userDir = root.appendingPathComponent("user-recipes", isDirectory: true)
        try fm.createDirectory(at: userDir, withIntermediateDirectories: true)

        let recipeStore = GameRecipeStore(userRecipesURL: userDir)
        let all = recipeStore.allRecipes()
        XCTAssertGreaterThanOrEqual(all.count, 15)
        XCTAssertEqual(Set(all.map(\.steamAppID)).count, all.count, "Each game must have one recipe")

        let palworld = try XCTUnwrap(recipeStore.recipe(forAppID: 1623730))
        XCTAssertEqual(palworld.id, "palworld")
        XCTAssertEqual(palworld.status, .verified)
        XCTAssertEqual(palworld.presets.count, 3)
        XCTAssertNotNil(palworld.vsyncSetting)
        XCTAssertNotNil(palworld.savePath)

        // Anti-cheat guardrail detects Apex Legends (1172470) as blocked on macOS.
        let apex = try XCTUnwrap(recipeStore.antiCheat(forAppID: 1172470))
        XCTAssertTrue(apex.blocksMacOS)
        XCTAssertFalse(apex.antiCheat.isEmpty)

        // User-local override replaces bundled recipe for the same Steam AppID.
        let customJSON = """
        {
          "id": "palworld",
          "steamAppID": 1623730,
          "name": "Palworld Custom",
          "status": "verified",
          "recommendedBackend": "dxmt",
          "metalFX": false,
          "launchArguments": ["-dx11"],
          "requiredRuntimes": [],
          "presets": []
        }
        """
        try customJSON.write(to: userDir.appendingPathComponent("1623730-custom.json"), atomically: true, encoding: .utf8)
        let overridden = try XCTUnwrap(recipeStore.recipe(forAppID: 1623730))
        XCTAssertEqual(overridden.name, "Palworld Custom")
        XCTAssertEqual(overridden.recommendedBackend, .dxmt)
    }

    func testRecipeVSyncReadWriteAndBottleConfigPersistence() throws {
        let fm = FileManager.default
        let bottle = try store.create("rcp", config: BottleConfig(graphics: .d3dmetal, engine: .standard))
        let cfg = bottle.driveC.appendingPathComponent("users/player/AppData/Local/Pal/Saved/Config/Windows")
        try fm.createDirectory(at: cfg, withIntermediateDirectories: true)
        let gus = cfg.appendingPathComponent("GameUserSettings.ini")
        try "[/Script/Engine.GameUserSettings]\nbUseVSync=False\nFrameRateLimit=60.000000\n"
            .write(to: gus, atomically: true, encoding: .isoLatin1)

        let recipeStore = GameRecipeStore.shared
        let palworld = try XCTUnwrap(recipeStore.recipe(forAppID: 1623730))
        XCTAssertEqual(recipeStore.readVSync(for: palworld, in: bottle), false)

        try recipeStore.writeVSync(true, for: palworld, in: bottle)
        XCTAssertEqual(recipeStore.readVSync(for: palworld, in: bottle), true)
        let text = try String(contentsOf: gus, encoding: .isoLatin1)
        XCTAssertTrue(text.contains("FrameRateLimit=0.000000"))

        // Verify installedRuntimes and selectedPresets decode cleanly on legacy and new bottles.
        let legacy = try JSONDecoder().decode(
            BottleConfig.self,
            from: Data(#"{"graphics":"d3dmetal","environment":{},"dllOverrides":{}}"#.utf8))
        XCTAssertEqual(legacy.installedRuntimes, [])
        XCTAssertEqual(legacy.selectedPresets, [:])

        var updated = try store.load("rcp")
        updated.config.selectedPresets["palworld"] = "balanced"
        try store.save(updated)
        XCTAssertEqual(try store.load("rcp").config.selectedPresets["palworld"], "balanced")
    }

    func testRuntimeInstallerDetectsInstalledRuntimes() throws {
        let fm = FileManager.default
        let bottle = try store.create("rt", config: BottleConfig(graphics: .d3dmetal))
        let engine = Engine(root: root.appendingPathComponent("dummy-engine"))
        let rtInstaller = RuntimeInstaller(runner: WineRunner(engine: engine, bottle: bottle), store: store)

        XCTAssertFalse(rtInstaller.isInstalled(.vcrun2022))
        XCTAssertFalse(rtInstaller.isInstalled(.vcrun2022x86))

        // Detecting vcrun2022 via DLL presence in system32.
        let sys32 = bottle.driveC.appendingPathComponent("windows/system32")
        try fm.createDirectory(at: sys32, withIntermediateDirectories: true)
        // Wine's own version of the DLL does not count.
        let dll = sys32.appendingPathComponent("vcruntime140_1.dll")
        var wineDLL = Data("MZ".utf8) + Data(count: 62)
        wineDLL.append(Data("Wine builtin DLL\0".utf8))
        try wineDLL.write(to: dll)
        XCTAssertFalse(rtInstaller.isInstalled(.vcrun2022))
        try (Data("MZ".utf8) + Data(count: 126)).write(to: dll)
        XCTAssertTrue(rtInstaller.isInstalled(.vcrun2022))
    }

    // MARK: - Player data safety

    private func installGame(_ profile: GameProfile, in bottle: Bottle, contents: Data = Data("MZ".utf8)) throws -> URL {
        let exe = MKSS(bottle: bottle).gameFolder(profile).appendingPathComponent(profile.executable)
        try FileManager.default.createDirectory(at: exe.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: exe)
        return exe
    }

    func testSwitchingPresetsKeepsPlayerSettings() throws {
        let bottle = try store.create("keep", config: BottleConfig(graphics: .d3dmetal, engine: .core))
        _ = try installGame(.palworld, in: bottle)
        let cfg = bottle.driveC.appendingPathComponent("users/u/AppData/Local/Pal/Saved/Config/Windows")
        try FileManager.default.createDirectory(at: cfg, withIntermediateDirectories: true)
        for name in ["Engine.ini", "GameUserSettings.ini"] {
            try "[Player]\r\nVolume=1\r\n".write(
                to: cfg.appendingPathComponent(name), atomically: true, encoding: .isoLatin1)
        }
        let recipe = try XCTUnwrap(GameRecipeStore.shared.recipe(forAppID: GameProfile.palworld.steamAppID))
        XCTAssertGreaterThan(recipe.presets.count, 1)
        try GameRecipeStore.shared.applyPreset(recipe.presets[0], for: recipe, in: bottle)

        // The player changes something in the game, then tries every preset.
        for name in ["Engine.ini", "GameUserSettings.ini"] {
            let url = cfg.appendingPathComponent(name)
            try IniFile.write(IniFile.setting("Volume", to: "7", in: "Player", of: try IniFile.read(url)), to: url)
        }
        for preset in recipe.presets.reversed() {
            try GameRecipeStore.shared.applyPreset(preset, for: recipe, in: bottle)
            for name in ["Engine.ini", "GameUserSettings.ini"] {
                let text = try IniFile.read(cfg.appendingPathComponent(name))
                XCTAssertEqual(IniFile.value(of: "Volume", in: "Player", of: text), "7", "\(name) after \(preset.id)")
            }
        }

        // Undoing leaves the player's file, without anything of ours.
        _ = try MKSS(bottle: bottle).restore(.palworld)
        for name in ["Engine.ini", "GameUserSettings.ini"] {
            XCTAssertEqual(try IniFile.read(cfg.appendingPathComponent(name)), "[Player]\r\nVolume=7\r\n", name)
        }
    }

    func testRestoreKeepsUpdatedExecutable() throws {
        let bottle = try store.create("upd", config: BottleConfig(graphics: .dxmt))
        let profile = GameProfile(
            id: "upd", title: "Upd", steamAppID: 3, installFolder: "Upd", executable: "Game.exe", backend: .dxmt,
            patches: [BytePatch(offset: 2, original: [1, 2], replacement: [9])])
        let exe = try installGame(profile, in: bottle, contents: Data([0x4D, 0x5A, 1, 2]))
        let mkss = MKSS(bottle: bottle)
        try mkss.apply(profile)
        XCTAssertEqual(mkss.patchState(profile), .patched)
        // A game update replaces the file; undoing must not bring the old one back.
        let updated = Data([0x4D, 0x5A, 7, 7, 7])
        try updated.write(to: exe)
        try mkss.restore(profile)
        XCTAssertEqual(try Data(contentsOf: exe), updated)
    }

    func testGameFolderFollowsOtherSteamLibraries() throws {
        let bottle = try store.create("lib2", config: BottleConfig(graphics: .dxmt))
        let library = SteamLibrary(bottle: bottle)
        try FileManager.default.createDirectory(at: library.steamAppsURL, withIntermediateDirectories: true)
        try #""libraryfolders" { \#n "path"  "C:\\Games" \#n }"#
            .write(to: library.steamAppsURL.appendingPathComponent("libraryfolders.vdf"), atomically: true, encoding: .utf8)
        let apps = bottle.driveC.appendingPathComponent("Games/steamapps")
        let game = apps.appendingPathComponent("common/Palworld")
        try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
        try "\"AppState\"\n{\n\t\"appid\"\t\t\"1623730\"\n\t\"name\"\t\t\"Palworld\"\n\t\"installdir\"\t\t\"Palworld\"\n}\n"
            .write(to: apps.appendingPathComponent("appmanifest_1623730.acf"), atomically: true, encoding: .utf8)
        XCTAssertEqual(
            MKSS(bottle: bottle).gameFolder(.palworld).standardizedFileURL, game.standardizedFileURL)
    }

    func testVSyncRefusesUTF16Settings() throws {
        let bottle = try store.create("bom", config: BottleConfig(graphics: .d3dmetal))
        let recipe = try XCTUnwrap(GameRecipeStore.shared.recipe(forAppID: GameProfile.palworld.steamAppID))
        let vsync = try XCTUnwrap(recipe.vsyncSetting)
        let dir = bottle.driveC.appendingPathComponent("users/u/AppData/Local/\(vsync.subpath)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let bytes = Data([0xFF, 0xFE, 0x5B, 0x00])
        try bytes.write(to: dir.appendingPathComponent(vsync.file))
        XCTAssertThrowsError(try GameRecipeStore.shared.writeVSync(true, for: recipe, in: bottle))
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(vsync.file)), bytes)
    }

    func testEngineBootstrapLocatesNestedWineRoot() throws {
        let fm = FileManager.default
        let stage = root.appendingPathComponent("stage", isDirectory: true)
        let nestedRoot = stage.appendingPathComponent("Wine Stable.app/Contents/Resources/wine", isDirectory: true)
        let nestedBin = nestedRoot.appendingPathComponent("bin", isDirectory: true)
        let nestedLib = nestedRoot.appendingPathComponent("lib/wine", isDirectory: true)
        try fm.createDirectory(at: nestedBin, withIntermediateDirectories: true)
        try fm.createDirectory(at: nestedLib, withIntermediateDirectories: true)
        let wine = nestedBin.appendingPathComponent("wine")
        try Data("#!/bin/sh\n".utf8).write(to: wine)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wine.path)

        let located = EngineBootstrap.locateExtractedWineRoot(in: stage, fileManager: fm)
        XCTAssertEqual(located?.standardizedFileURL, nestedRoot.standardizedFileURL)

        // Upstream wine-11.0 downloaded by EngineBootstrap must NOT be classified as a CrossOver build,
        // and must default to DXMT (never legacy Wine 7.7 GPTK where modern Steam crashes).
        let installer = GraphicsInstaller(enginesRoot: root.appendingPathComponent("eng"))
        let bootstrap = EngineBootstrap(installer: installer, store: store)
        let upstream = Engine(root: installer.upstreamWineEngineURL)
        XCTAssertFalse(installer.isCrossOverBuild(upstream))
        XCTAssertEqual(installer.family(of: .d3dmetal, base: upstream), "gptk")
        XCTAssertEqual(installer.family(of: .dxmt, base: upstream), "wine")
        XCTAssertEqual(bootstrap.preferredBackend(for: upstream, macOSMajor: 26), .dxmt)

        let direct = Engine(root: installer.directEngineURL)
        XCTAssertTrue(installer.isCrossOverBuild(direct))
        XCTAssertEqual(bootstrap.preferredBackend(for: direct, macOSMajor: 26), .d3dmetal)
        XCTAssertEqual(bootstrap.preferredBackend(for: direct, macOSMajor: 15), .dxmt)

        // Localized setup step progress messages exist in both English and Thai.
        XCTAssertFalse(EngineBootstrap.SetupStep.downloadingWine.localizedMessage(thai: false).isEmpty)
        XCTAssertFalse(EngineBootstrap.SetupStep.downloadingWine.localizedMessage(thai: true).isEmpty)
    }

    // MARK: - Phase 3 (Custom .exe, Epic Library, Unified LibraryGame, Privacy-Redacted Report)

    func testCustomGameStoreAddDeduplicateFindAndRemove() throws {
        let storeURL = root.appendingPathComponent("custom-games.json")
        let customStore = CustomGameStore(fileURL: storeURL)
        let exePath = root.appendingPathComponent("MyIndieGame.exe").path
        try Data("MZ".utf8).write(to: URL(fileURLWithPath: exePath))

        let first = try customStore.add(executablePath: exePath, bottleName: "steam", arguments: ["-windowed"])
        XCTAssertEqual(first.name, "MyIndieGame")
        XCTAssertEqual(first.arguments, ["-windowed"])

        // Adding the exact same executable+bottle deduplicates cleanly.
        let duplicate = try customStore.add(executablePath: exePath, bottleName: "steam")
        XCTAssertEqual(duplicate.id, first.id)
        XCTAssertEqual(customStore.list().count, 1)

        // Lookup by name (case-insensitive) and LibraryGame wrapper.
        let found = try XCTUnwrap(customStore.find("myindiegame"))
        let wrapped = LibraryGame(found)
        XCTAssertEqual(wrapped.source, .custom)
        XCTAssertTrue(wrapped.isInstalled)
        XCTAssertEqual(wrapped.name, "MyIndieGame")

        // Remove cleanly.
        XCTAssertTrue(try customStore.remove(idOrName: "MyIndieGame"))
        XCTAssertTrue(customStore.list().isEmpty)
    }

    func testEpicLibraryParsesInstalledAndMetadataJSON() throws {
        let fm = FileManager.default
        let toolsRoot = root.appendingPathComponent("tools", isDirectory: true)
        let epic = Epic(toolsRoot: toolsRoot, fileManager: fm)
        let cfg = epic.configDirectory
        let metaDir = cfg.appendingPathComponent("metadata", isDirectory: true)
        try fm.createDirectory(at: metaDir, withIntermediateDirectories: true)

        let installedJSON = """
        {
          "Sugar": {
            "title": "Rocket League",
            "install_path": "/tmp/Games/RocketLeague",
            "install_size": 24000000000,
            "executable": "Binaries/Win64/RocketLeague.exe"
          }
        }
        """
        try installedJSON.write(to: cfg.appendingPathComponent("installed.json"), atomically: true, encoding: .utf8)

        let ownedMeta = """
        {
          "app_name": "Curry",
          "app_title": "Control Ultimate Edition",
          "asset_infos": { "Windows": { "app_name": "Curry" } }
        }
        """
        let macOnlyMeta = """
        {
          "app_name": "MacOnlyApp",
          "app_title": "Mac Only Tool",
          "asset_infos": { "Mac": { "app_name": "MacOnlyApp" } }
        }
        """
        try ownedMeta.write(to: metaDir.appendingPathComponent("Curry.json"), atomically: true, encoding: .utf8)
        try macOnlyMeta.write(to: metaDir.appendingPathComponent("MacOnlyApp.json"), atomically: true, encoding: .utf8)

        let lib = EpicLibrary(epic: epic, fileManager: fm)
        let installed = lib.installedGames()
        XCTAssertEqual(installed.count, 1)
        XCTAssertEqual(installed[0].title, "Rocket League")
        XCTAssertEqual(installed[0].formattedSize, "24.0 GB")
        XCTAssertEqual(LibraryGame(installed[0]).source, .epic)

        let uninstalled = lib.uninstalledOwnedGames(excluding: installed)
        XCTAssertEqual(uninstalled.map(\.appName), ["Curry"])
        XCTAssertEqual(uninstalled[0].title, "Control Ultimate Edition")
    }

    func testQuickExitIsReportedOnceAndOnlyForShortRuns() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bridge-quick-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let quick = QuickExit(bottle: Bottle(name: "steam", url: folder, config: BottleConfig()))
        XCTAssertNil(quick.take())
        quick.record(game: "Palworld", ranFor: 5)
        XCTAssertEqual(quick.take(), "Palworld")
        XCTAssertNil(quick.take(), "A crash is reported once")
        quick.record(game: "Palworld", ranFor: 5)
        quick.record(game: "Palworld", ranFor: 600)
        XCTAssertNil(quick.take(), "A normal session clears an older note")
    }

    func testUnrealSettingsWorkForAnyProjectAndKeepOtherLines() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bridge-ue-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = folder.appendingPathComponent("drive_c/users/player/AppData/Local/SomeGame/Saved/Config/WindowsNoEditor")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        let file = config.appendingPathComponent("GameUserSettings.ini")
        try """
        [/Script/Engine.GameUserSettings]
        bUseVSync=False
        Mine=1

        [ScalabilityGroups]
        sg.ResolutionQuality=80
        sg.ShadowQuality=1
        sg.TextureQuality=2

        """.write(to: file, atomically: true, encoding: .isoLatin1)
        let bottle = Bottle(name: "steam", url: folder, config: BottleConfig())
        var settings = try XCTUnwrap(UnrealSettings(project: "SomeGame", in: bottle))
        XCTAssertEqual(settings.values, [.shadows: 1, .textures: 2])
        XCTAssertNil(settings.overall)
        XCTAssertEqual(settings.vsync, false)

        try settings.set(.effects, to: 3) // Not in the game's file, so left alone.
        try settings.setAll(to: 9)
        try settings.setVSync(true)
        XCTAssertEqual(settings.overall, 3)
        XCTAssertEqual(UnrealSettings(project: "SomeGame", in: bottle), settings)
        let text = try String(contentsOf: file, encoding: .isoLatin1)
        XCTAssertTrue(text.contains("Mine=1") && text.contains("sg.ResolutionQuality=80"))
        XCTAssertFalse(text.contains("sg.EffectsQuality"))
        XCTAssertNil(UnrealSettings(project: "Missing", in: bottle))
        XCTAssertNil(UnrealSettings(project: "../SomeGame", in: bottle))
    }

    func testDownloadPercentStaysInRange() {
        XCTAssertEqual(GraphicsInstaller.percent(of: 0, total: 200), 0)
        XCTAssertEqual(GraphicsInstaller.percent(of: 50, total: 200), 25)
        XCTAssertEqual(GraphicsInstaller.percent(of: 300, total: 200), 100)
        XCTAssertEqual(GraphicsInstaller.percent(of: 5, total: 0), 0)
    }

    func testDiagnosticsReportRedactsPersonalUsernamesAndPaths() {
        let raw = """
        Path: /Users/alice/Library/Application Support/Bridge/Bottles/steam
        Wine: C:\\users\\alice\\AppData\\Local\\Pal
        Unix: drive_c/users/alice/Documents
        Owner: alice logged in
        """
        let redacted = DiagnosticsReport.redact(raw, username: "alice", homePath: "/Users/alice")
        XCTAssertFalse(redacted.contains("alice"))
        XCTAssertTrue(redacted.contains("~/Library/Application Support/Bridge/Bottles/steam"))
        XCTAssertTrue(redacted.contains("users\\<user>"))
        XCTAssertTrue(redacted.contains("users/<user>"))
    }

    // MARK: - AutoOptimizer (Unlisted Game Detection & Safe Auto-Fixes)

    func testAutoOptimizerDetectsUnrealDX12DLSSAndAppliesDriverFix() throws {
        let fm = FileManager.default
        let gameDir = root.appendingPathComponent("UnknownUE5Game", isDirectory: true)
        let binDir = gameDir.appendingPathComponent("MyProject/Binaries/Win64", isDirectory: true)
        try fm.createDirectory(at: binDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: gameDir.appendingPathComponent("Engine/Binaries/Win64"), withIntermediateDirectories: true)

        // Build a minimal valid PE32+ executable importing d3d12.dll and vcruntime140_1.dll.
        let exeURL = binDir.appendingPathComponent("MyProject-Win64-Shipping.exe")
        try makeMinimalPE64(importing: ["KERNEL32.dll", "d3d12.dll", "vcruntime140_1.dll", "d3dcompiler_47.dll"])
            .write(to: exeURL)
        try Data().write(to: binDir.appendingPathComponent("nvngx_dlss.dll"))

        let analysis = AutoOptimizer.analyze(path: gameDir, fileManager: fm)
        XCTAssertEqual(analysis.engine, .unreal)
        XCTAssertEqual(analysis.unrealProjectName, "MyProject")
        XCTAssertTrue(analysis.graphicsAPIs.contains(.dx12))
        XCTAssertTrue(analysis.hasDLSS)
        XCTAssertEqual(analysis.recommendedBackend, .d3dmetal)
        XCTAssertTrue(analysis.recommendMetalFX)
        XCTAssertTrue(analysis.requiredRuntimes.contains(.vcrun2022))
        XCTAssertNil(analysis.antiCheat)

        // Verify safe Unreal NVIDIA driver warning auto-fix when MetalFX is enabled.
        let store = BottleStore(root: root.appendingPathComponent("bottles"))
        let bottle = try store.create("ue-auto", config: BottleConfig(graphics: .d3dmetal, metalFX: true))
        let cfgDir = bottle.driveC.appendingPathComponent("users/player/AppData/Local/MyProject/Saved/Config/Windows")
        try fm.createDirectory(at: cfgDir, withIntermediateDirectories: true)
        let engineIni = cfgDir.appendingPathComponent("Engine.ini")
        try "[/Script/Engine.RendererSettings]\nr.Fog=1\n".write(to: engineIni, atomically: true, encoding: .utf8)

        let fixes = AutoOptimizer.applySafeFixes(for: analysis, in: bottle, fileManager: fm)
        XCTAssertEqual(fixes.count, 1)
        let updatedIni = try String(contentsOf: engineIni, encoding: .utf8)
        XCTAssertTrue(updatedIni.contains("r.WarnOfBadDrivers=0"))
    }

    func testAutoOptimizerDetectsUnityDX11AndOnDiskAntiCheat() throws {
        let fm = FileManager.default
        let unityDir = root.appendingPathComponent("UnknownUnityCoop", isDirectory: true)
        try fm.createDirectory(at: unityDir.appendingPathComponent("Game_Data"), withIntermediateDirectories: true)
        try fm.createDirectory(at: unityDir.appendingPathComponent("EasyAntiCheat"), withIntermediateDirectories: true)
        try Data().write(to: unityDir.appendingPathComponent("UnityPlayer.dll"))
        try makeMinimalPE64(importing: ["d3d11.dll"]).write(to: unityDir.appendingPathComponent("Game.exe"))

        let analysis = AutoOptimizer.analyze(path: unityDir, fileManager: fm)
        XCTAssertEqual(analysis.engine, .unity)
        XCTAssertEqual(analysis.graphicsAPIs, [.dx11])
        XCTAssertEqual(analysis.recommendedBackend, .dxmt)
        XCTAssertEqual(analysis.antiCheat?.name, "Easy Anti-Cheat")
    }

    func testSteamCleanStaleWebHelperCacheRemovesGPUCaches() throws {
        let fm = FileManager.default
        let store = BottleStore(root: root.appendingPathComponent("bottles-cache"))
        let bottle = try store.create("cache-test")
        let cache = bottle.driveC.appendingPathComponent("users/player/AppData/Local/Steam/htmlcache", isDirectory: true)
        try fm.createDirectory(at: cache.appendingPathComponent("GrShaderCache"), withIntermediateDirectories: true)
        try fm.createDirectory(at: cache.appendingPathComponent("GraphiteDawnCache"), withIntermediateDirectories: true)
        try Data("lock".utf8).write(to: cache.appendingPathComponent("lockfile"))
        try Data("keep".utf8).write(to: cache.appendingPathComponent("Cookies"))

        let steam = Steam(runner: WineRunner(engine: Engine(root: root), bottle: bottle))
        steam.cleanStaleWebHelperCache(fullReset: false, fileManager: fm)
        XCTAssertFalse(fm.fileExists(atPath: cache.appendingPathComponent("GrShaderCache").path))
        XCTAssertFalse(fm.fileExists(atPath: cache.appendingPathComponent("GraphiteDawnCache").path))
        XCTAssertFalse(fm.fileExists(atPath: cache.appendingPathComponent("lockfile").path))
        XCTAssertTrue(fm.fileExists(atPath: cache.appendingPathComponent("Cookies").path))

        steam.cleanStaleWebHelperCache(fullReset: true, fileManager: fm)
        XCTAssertFalse(fm.fileExists(atPath: cache.path))
    }

    /// Synthesizes a minimal valid PE32+ image whose Import Table lists `dlls`.
    private func makeMinimalPE64(importing dlls: [String]) -> Data {
        var data = Data(count: 0x1000)
        // DOS Header: "MZ" and e_lfanew = 0x80
        data[0] = 0x4D; data[1] = 0x5A
        writeU32(&data, at: 0x3C, 0x80)
        // PE signature at 0x80
        data[0x80] = 0x50; data[0x81] = 0x45; data[0x82] = 0x00; data[0x83] = 0x00
        // COFF: NumberOfSections = 1 (offset 0x86), SizeOfOptionalHeader = 0xF0 (offset 0x94)
        writeU16(&data, at: 0x86, 1)
        writeU16(&data, at: 0x94, 0xF0)
        // Optional header at 0x98: Magic = 0x20B (PE32+), NumberOfRvaAndSizes = 16
        let opt = 0x98
        writeU16(&data, at: opt, 0x20B)
        writeU32(&data, at: opt + 108, 16)
        // DataDirectory[1] (Import Table): RVA = 0x2000, Size = 0x200
        writeU32(&data, at: opt + 112 + 8, 0x2000)
        writeU32(&data, at: opt + 112 + 12, 0x200)
        // Single section header at opt + 0xF0 = 0x188: VA = 0x2000, VSize = 0x600, RawOff = 0x400, RawSize = 0x600
        let sec = opt + 0xF0
        writeU32(&data, at: sec + 8, 0x600)
        writeU32(&data, at: sec + 12, 0x2000)
        writeU32(&data, at: sec + 16, 0x600)
        writeU32(&data, at: sec + 20, 0x400)
        // Import descriptors at file offset 0x400 (RVA 0x2000); names at file offset 0x600 (RVA 0x2200)
        var descOff = 0x400
        var nameOff = 0x600
        for name in dlls {
            let nameRVA = UInt32(0x2000 + (nameOff - 0x400))
            writeU32(&data, at: descOff, 1)          // OriginalFirstThunk (non-zero)
            writeU32(&data, at: descOff + 12, nameRVA)
            writeU32(&data, at: descOff + 16, 1)     // FirstThunk (non-zero)
            let bytes = Array(name.utf8) + [0]
            data.replaceSubrange(nameOff..<(nameOff + bytes.count), with: bytes)
            descOff += 20
            nameOff += bytes.count
        }
        return data
    }

    private func writeU16(_ data: inout Data, at offset: Int, _ value: UInt16) {
        data[offset] = UInt8(value & 0xFF)
        data[offset + 1] = UInt8((value >> 8) & 0xFF)
    }

    private func writeU32(_ data: inout Data, at offset: Int, _ value: UInt32) {
        data[offset] = UInt8(value & 0xFF)
        data[offset + 1] = UInt8((value >> 8) & 0xFF)
        data[offset + 2] = UInt8((value >> 16) & 0xFF)
        data[offset + 3] = UInt8((value >> 24) & 0xFF)
    }

    func testUnrealProjectComesFromTheFolderNotTheProgram() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ue-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Pal/Binaries/Win64")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try makeMinimalPE64(importing: ["d3d12.dll"])
            .write(to: folder.appendingPathComponent("Palworld-Win64-Shipping.exe"))
        XCTAssertEqual(AutoOptimizer.analyze(path: root).unrealProjectName, "Pal")
    }

    // MARK: - Starting games

    func testDetachedLaunchRunsTheProgramAndReportsItsEnd() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("launch \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        func finish(_ launch: DetachedLaunch) -> Int32? {
            for _ in 0..<100 {
                if let status = launch.exitStatus() { return status }
                Thread.sleep(forTimeInterval: 0.05)
            }
            return nil
        }
        let status = folder.appendingPathComponent(".status")
        let good = try DetachedLaunch(
            URL(fileURLWithPath: "/bin/echo"), arguments: ["two words", "$HOME"],
            log: folder.appendingPathComponent("a.log"), statusFile: status)
        XCTAssertEqual(finish(good), 0)
        XCTAssertEqual(try String(contentsOf: good.log, encoding: .utf8), "two words $HOME\n")

        let bad = try DetachedLaunch(
            URL(fileURLWithPath: "/usr/bin/false"), arguments: [],
            log: folder.appendingPathComponent("b.log"), statusFile: status)
        XCTAssertEqual(finish(bad), 1)
    }

    func testDetachedLaunchNoticesALauncherThatVanished() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("launch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let launch = try DetachedLaunch(
            URL(fileURLWithPath: "/bin/sleep"), arguments: ["5"],
            log: folder.appendingPathComponent("a.log"), statusFile: folder.appendingPathComponent(".status"))
        XCTAssertNil(launch.exitStatus())
        kill(launch.pid, SIGKILL)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(launch.exitStatus(), -1)
    }

    // MARK: - Hot corners and leftover programs

    func testHotCornersComeBackAfterAnInterruptedGame() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("corners-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var dock = ["wvous-bl-corner": 5, "wvous-tl-corner": 10, "wvous-br-corner": 1]
        func corners() -> HotCorners {
            HotCorners(saveFile: file, read: { dock[$0] }, write: { dock.merge($0) { _, new in new } })
        }
        corners().pause()
        XCTAssertEqual(dock, ["wvous-bl-corner": 1, "wvous-tl-corner": 1, "wvous-br-corner": 1])
        // A second start must not save the paused values over the originals.
        corners().pause()
        corners().restore()
        XCTAssertEqual(dock, ["wvous-bl-corner": 5, "wvous-tl-corner": 10, "wvous-br-corner": 1])
        XCTAssertFalse(corners().isPaused)
    }

    func testHotCornersKeepAChoiceMadeDuringTheGame() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("corners-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var dock = ["wvous-bl-corner": 5]
        let corners = HotCorners(saveFile: file, read: { dock[$0] }, write: { dock.merge($0) { _, new in new } })
        corners.pause()
        dock["wvous-bl-corner"] = 4
        corners.restore()
        XCTAssertEqual(dock["wvous-bl-corner"], 4)
    }

    func testOnlyProgramsWithoutAWineserverAreStranded() {
        let game: (pid_t, [String]) = (10, ["/e/bin/wine", "C:\\Games\\Game.exe", "WINEPREFIX=/b"])
        let server: (pid_t, [String]) = (11, ["/e/bin/wineserver", "WINEPREFIX=/b"])
        let shell: (pid_t, [String]) = (12, ["/bin/zsh", "WINEPREFIX=/b"])
        XCTAssertEqual(WineRunner.strandedPIDs([game, shell]), [10])
        XCTAssertEqual(WineRunner.strandedPIDs([game, server]), [])
    }
}

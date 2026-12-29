import XCTest
@testable import BridgeCore

final class BridgeCoreTests: XCTestCase {
    var root: URL!
    var store: BottleStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("bridge-tests-\(UUID().uuidString)")
        store = BottleStore(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testCreateLoadListDelete() throws {
        let created = try store.create("games", config: BottleConfig(graphics: .dxmt))
        XCTAssertEqual(try store.load("games"), created)
        XCTAssertEqual(try store.list().map(\.name), ["games"])
        try store.delete("games")
        XCTAssertEqual(try store.list(), [])
    }

    func testCreateTwiceFails() throws {
        _ = try store.create("games")
        XCTAssertThrowsError(try store.create("games")) {
            XCTAssertEqual($0 as? BottleStore.StoreError, .alreadyExists("games"))
        }
    }

    func testRejectsNamesThatEscapeTheStore() {
        for name in ["", "..", "../x", "a/b", ".hidden", "has space"] {
            XCTAssertThrowsError(try store.create(name), name) {
                XCTAssertEqual($0 as? BottleStore.StoreError, .invalidName(name))
            }
        }
    }

    func testLoadMissingBottleFails() {
        XCTAssertThrowsError(try store.load("nope")) {
            XCTAssertEqual($0 as? BottleStore.StoreError, .notFound("nope"))
        }
    }

    func testListIgnoresFoldersThatAreNotBottles() throws {
        _ = try store.create("real")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("stray"), withIntermediateDirectories: true)
        XCTAssertEqual(try store.list().map(\.name), ["real"])
    }

    func testEnvironmentPointsWineAtTheBottle() throws {
        let bottle = try store.create("games")
        let runner = WineRunner(engine: Engine(root: URL(fileURLWithPath: "/nowhere")), bottle: bottle)
        let env = runner.environment(base: ["PATH": "/usr/bin"])
        XCTAssertEqual(env["WINEPREFIX"], bottle.url.path)
        XCTAssertEqual(env["PATH"], "/usr/bin")
        XCTAssertEqual(env["WINEDEBUG"], "fixme-all,err-sync")
        XCTAssertEqual(env["ROSETTA_ADVERTISE_AVX"], "1")
        XCTAssertEqual(env["DOTNET_EnableWriteXorExecute"], "0")
        XCTAssertEqual(env["WINEDLLOVERRIDES"], "mscoree=d;mshtml=d")
    }

    func testGraphicsBackendAddsDllOverrides() throws {
        let bottle = try store.create("games", config: BottleConfig(graphics: .dxvk))
        let runner = WineRunner(engine: Engine(root: URL(fileURLWithPath: "/nowhere")), bottle: bottle)
        XCTAssertEqual(
            runner.environment(base: [:])["WINEDLLOVERRIDES"],
            "d3d10core=n,b;d3d11=n,b;mscoree=d;mshtml=d")
    }

    func testBottleConfigAndExtraOverrideDefaults() throws {
        let config = BottleConfig(
            graphics: .dxvk,
            environment: ["DXVK_HUD": "fps", "WINEDEBUG": "-all"],
            dllOverrides: ["d3d9": "b", "mscoree": "n"])
        let bottle = try store.create("games", config: config)
        let runner = WineRunner(engine: Engine(root: URL(fileURLWithPath: "/nowhere")), bottle: bottle)
        let env = runner.environment(base: ["WINEDEBUG": "+all"], extra: ["DXVK_HUD": "full"])
        XCTAssertEqual(env["WINEDEBUG"], "-all")
        XCTAssertEqual(env["DXVK_HUD"], "full")
        XCTAssertEqual(
            env["WINEDLLOVERRIDES"],
            "d3d10core=n,b;d3d11=n,b;d3d9=b;mscoree=n;mshtml=d")
    }

    func testLocateHonoursOverrideAndReportsFailure() throws {
        let fake = root.appendingPathComponent("engine/bin")
        try FileManager.default.createDirectory(at: fake, withIntermediateDirectories: true)
        let wine = fake.appendingPathComponent("wine")
        FileManager.default.createFile(
            atPath: wine.path, contents: Data("#!/bin/sh\n".utf8),
            attributes: [.posixPermissions: 0o755])
        let engine = try Engine.locate(environment: ["BRIDGE_WINE_ROOT": root.appendingPathComponent("engine").path])
        XCTAssertEqual(engine.wine.path, wine.path)
    }

    func testDxmtOverlayReplacesEngineDlls() throws {
        let fm = FileManager.default
        let dxmt = root.appendingPathComponent("dxmt")
        let engine = root.appendingPathComponent("engine")
        for arch in ["x86_64-windows", "x86_64-unix"] {
            try fm.createDirectory(at: dxmt.appendingPathComponent(arch), withIntermediateDirectories: true)
            try fm.createDirectory(
                at: engine.appendingPathComponent("lib/wine/\(arch)"), withIntermediateDirectories: true)
        }
        // DXMT also ships i386 DLLs; an engine without that folder must be left alone.
        try fm.createDirectory(at: dxmt.appendingPathComponent("i386-windows"), withIntermediateDirectories: true)
        try Data("new".utf8).write(to: dxmt.appendingPathComponent("x86_64-windows/d3d11.dll"))
        try Data("so".utf8).write(to: dxmt.appendingPathComponent("x86_64-unix/winemetal.so"))
        try Data("x".utf8).write(to: dxmt.appendingPathComponent("i386-windows/d3d11.dll"))
        let builtin = engine.appendingPathComponent("lib/wine/x86_64-windows/d3d11.dll")
        try Data("old".utf8).write(to: builtin)

        try GraphicsInstaller.overlay(dxmt: dxmt, onto: engine, fileManager: fm)

        XCTAssertEqual(try String(contentsOf: builtin), "new")
        XCTAssertTrue(fm.fileExists(atPath: engine.appendingPathComponent("lib/wine/x86_64-unix/winemetal.so").path))
        XCTAssertFalse(fm.fileExists(atPath: engine.appendingPathComponent("lib/wine/i386-windows").path))
    }

    func testChecksumOfKnownContent() throws {
        let file = root.appendingPathComponent("abc")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: file)
        XCTAssertEqual(
            try GraphicsInstaller.sha256(of: file),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testEngineForBackendReportsWhatIsMissing() throws {
        let installer = GraphicsInstaller(enginesRoot: root.appendingPathComponent("engines"))
        let base = Engine(root: URL(fileURLWithPath: "/nowhere"))
        XCTAssertEqual(try installer.engine(for: .wined3d, base: base), base)
        XCTAssertThrowsError(try installer.engine(for: .dxvk, base: base))
    }

    func testBattleNetStartsWithItsRendererOptions() throws {
        let bottle = try store.create("bn")
        XCTAssertFalse(BattleNet.isInstalled(in: bottle))
        let runner = WineRunner(engine: Engine(root: URL(fileURLWithPath: "/nowhere")), bottle: bottle)
        XCTAssertThrowsError(try BattleNet(runner: runner).launch())

        let plain = BattleNet.arguments()
        XCTAssertEqual(plain.first, #"C:\Program Files (x86)\Battle.net\Battle.net.exe"#)
        XCTAssertTrue(plain.contains("--use-angle=swiftshader"))
        XCTAssertFalse(plain.contains { $0.hasPrefix("--exec") })
        XCTAssertEqual(BattleNet.arguments(game: BattleNet.overwatch).last, "--exec=launch Pro")
    }

    func testBottleWithoutAnEngineKeyIsOnTheStandardLine() throws {
        let old = Data(#"{"graphics":"dxmt","environment":{},"dllOverrides":{}}"#.utf8)
        let config = try JSONDecoder().decode(BottleConfig.self, from: old)
        XCTAssertEqual(config.engine, .standard)
        XCTAssertEqual(config.graphics, .dxmt)

        let tuned = BottleConfig(graphics: .dxmt, engine: .tuned)
        let again = try JSONDecoder().decode(BottleConfig.self, from: try JSONEncoder().encode(tuned))
        XCTAssertEqual(again, tuned)
    }

    /// A folder that passes for an engine: an executable `bin/wine` and the DLL folders.
    private func makeEngine(at url: URL) throws -> Engine {
        let fm = FileManager.default
        try fm.createDirectory(at: url.appendingPathComponent("bin"), withIntermediateDirectories: true)
        for arch in ["x86_64-windows", "x86_64-unix"] {
            try fm.createDirectory(
                at: url.appendingPathComponent("lib/wine/\(arch)"), withIntermediateDirectories: true)
        }
        let wine = url.appendingPathComponent("bin/wine")
        try Data("#!/bin/sh\n".utf8).write(to: wine)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wine.path)
        try Data("wined3d".utf8).write(to: url.appendingPathComponent("lib/wine/x86_64-windows/d3d11.dll"))
        return Engine(root: url)
    }

    func testTunedLineNeedsTheEngineBuiltOnThisMac() throws {
        let installer = GraphicsInstaller(enginesRoot: root.appendingPathComponent("engines"))
        XCTAssertThrowsError(try installer.baseEngine(for: .tuned)) { error in
            XCTAssertTrue("\(error)".contains("has not been built"))
        }
        let tuned = try makeEngine(at: installer.tunedEngineURL)
        XCTAssertEqual(try installer.baseEngine(for: .tuned), tuned)
        XCTAssertTrue(installer.isTunedBuild(tuned))
        XCTAssertTrue(installer.isCrossOverBuild(tuned))
        XCTAssertFalse(installer.isTunedBuild(Engine(root: installer.crossOverEngineURL)))
    }

    func testEachLineGetsItsOwnGraphicsEngines() throws {
        let installer = GraphicsInstaller(enginesRoot: root.appendingPathComponent("engines"))
        let standard = Engine(root: installer.crossOverEngineURL)
        let core = Engine(root: installer.coreEngineURL)
        let tuned = Engine(root: installer.tunedEngineURL)
        // Standard and core use stock DXMT v0.81 and D3DMetal 3.0-3; tuned uses its custom DXMT.
        XCTAssertEqual(try installer.dxmtEngineURL(base: standard).lastPathComponent, "cxwine-11.0-dxmt-v0.81")
        XCTAssertEqual(installer.d3dMetalEngineURL(base: standard).lastPathComponent, "cxwine-11.0-d3dmetal-3.0-3")
        XCTAssertEqual(try installer.dxmtEngineURL(base: core).lastPathComponent, "cxwine-11.0-core-1-dxmt-v0.81")
        XCTAssertEqual(installer.d3dMetalEngineURL(base: core).lastPathComponent, "cxwine-11.0-core-1-d3dmetal-3.0-3")
        XCTAssertEqual(
            try installer.dxmtEngineURL(base: tuned).lastPathComponent, "cxwine-11.0-recall-1.6.7-dxmt-recall-1.6.7")
        XCTAssertEqual(
            installer.d3dMetalEngineURL(base: tuned).lastPathComponent, "cxwine-11.0-recall-1.6.7-d3dmetal-3.0-3")
    }

    func testTunedDXMTComesFromTheLocalBuildNotADownload() throws {
        let fm = FileManager.default
        let installer = GraphicsInstaller(enginesRoot: root.appendingPathComponent("engines"))
        let tuned = try makeEngine(at: installer.tunedEngineURL)
        XCTAssertThrowsError(try installer.install(.dxmt, base: tuned)) { error in
            XCTAssertTrue("\(error)".contains("dxmt-recall"))
        }
        for arch in ["x86_64-windows", "x86_64-unix"] {
            try fm.createDirectory(
                at: installer.tunedDXMTURL.appendingPathComponent(arch), withIntermediateDirectories: true)
        }
        try Data("dxmt".utf8).write(to: installer.tunedDXMTURL.appendingPathComponent("x86_64-windows/d3d11.dll"))
        try Data("so".utf8).write(to: installer.tunedDXMTURL.appendingPathComponent("x86_64-unix/winemetal.so"))

        let engine = try installer.install(.dxmt, base: tuned)

        XCTAssertEqual(engine.root.lastPathComponent, "cxwine-11.0-recall-1.6.7-dxmt-recall-1.6.7")
        let dll = "lib/wine/x86_64-windows/d3d11.dll"
        XCTAssertEqual(try String(contentsOf: engine.root.appendingPathComponent(dll)), "dxmt")
        // The engine it was cloned from keeps its own DLL.
        XCTAssertEqual(try String(contentsOf: tuned.root.appendingPathComponent(dll)), "wined3d")
        XCTAssertEqual(try installer.engine(for: .dxmt, base: tuned), engine)
    }

    func testEpicCommandLinesUseTheBottleAndEngine() throws {
        let bottle = try store.create("games")
        let runner = WineRunner(engine: Engine(root: URL(fileURLWithPath: "/engine")), bottle: bottle)
        XCTAssertEqual(
            Epic.installArguments(app: "Fortnite", bottle: bottle),
            ["install", "Fortnite", "--platform", "Windows", "--base-path", bottle.url.path + "/drive_c/Games"])
        XCTAssertEqual(
            Epic.launchArguments(app: "Fortnite", runner: runner),
            ["launch", "Fortnite", "--wine", "/engine/bin/wine", "--wine-prefix", bottle.url.path])
    }

    func testEpicReportsWhenLegendaryIsMissing() {
        let epic = Epic(toolsRoot: root.appendingPathComponent("tools"))
        XCTAssertFalse(epic.isInstalled)
        XCTAssertThrowsError(try epic.list())
    }

    func testSteamIsNotInstalledInAFreshBottle() throws {
        let bottle = try store.create("games")
        let steam = Steam(runner: WineRunner(engine: Engine(root: URL(fileURLWithPath: "/engine")), bottle: bottle))
        XCTAssertFalse(steam.isInstalled)
        XCTAssertThrowsError(try steam.launch())
    }

    func testD3DMetalIsItsOwnEngineFamily() {
        XCTAssertEqual(GraphicsBackend.dxmt.engineFamily, GraphicsBackend.wined3d.engineFamily)
        XCTAssertNotEqual(GraphicsBackend.d3dmetal.engineFamily, GraphicsBackend.dxmt.engineFamily)
    }

    func testMSyncIsEnabledOnlyWhereTheEngineHasIt() throws {
        let bottle = try store.create("games")
        let plain = Engine(root: root.appendingPathComponent("plain"))
        XCTAssertNil(WineRunner(engine: plain, bottle: bottle).environment(base: [:])["WINEMSYNC"])

        let patched = Engine(root: root.appendingPathComponent("patched"))
        let core = patched.root.appendingPathComponent("lib/wine/x86_64-unix")
        try FileManager.default.createDirectory(at: core, withIntermediateDirectories: true)
        try Data("\u{0}junk\u{0}WINEMSYNC\u{0}more".utf8).write(to: core.appendingPathComponent("ntdll.so"))
        XCTAssertEqual(WineRunner(engine: patched, bottle: bottle).environment(base: [:])["WINEMSYNC"], "1")
        XCTAssertEqual(
            WineRunner(engine: patched, bottle: bottle).environment(base: ["WINEMSYNC": "0"])["WINEMSYNC"], "0")
    }

    func testEngineFallsBackToWine64() throws {
        let bin = root.appendingPathComponent("old/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        FileManager.default.createFile(
            atPath: bin.appendingPathComponent("wine64").path, contents: Data(),
            attributes: [.posixPermissions: 0o755])
        XCTAssertEqual(Engine(root: root.appendingPathComponent("old")).wine.lastPathComponent, "wine64")
        XCTAssertEqual(Engine(root: URL(fileURLWithPath: "/nowhere")).wine.lastPathComponent, "wine")
    }

    func testWebHelperWrapperReplacesHelperAndSurvivesSteamUpdates() throws {
        let fm = FileManager.default
        let bottle = try store.create("games")
        let steam = Steam(runner: WineRunner(engine: Engine(root: URL(fileURLWithPath: "/engine")), bottle: bottle))
        let helper = steam.webHelperDirectory.appendingPathComponent("steamwebhelper.exe")
        let real = steam.webHelperDirectory.appendingPathComponent("steamwebhelper_real.exe")

        // Steam has not downloaded its helper yet: nothing to do.
        XCTAssertNil(steam.isWebHelperWrapped)
        try steam.installWebHelperWrapper()
        XCTAssertNil(steam.isWebHelperWrapped)

        // Bigger than the wrapper, like the real helper.
        let v1 = Data(repeating: 1, count: WebHelperWrapper.executable.count + 1000)
        try fm.createDirectory(at: steam.webHelperDirectory, withIntermediateDirectories: true)
        try v1.write(to: helper)
        XCTAssertEqual(steam.isWebHelperWrapped, false)
        try steam.installWebHelperWrapper()
        XCTAssertEqual(steam.isWebHelperWrapped, true)
        XCTAssertEqual(try Data(contentsOf: real), v1)
        // Same size as the original, so Steam's size check passes.
        XCTAssertEqual(try Data(contentsOf: helper).count, v1.count)

        // Calling again must not treat the wrapper as the original.
        try steam.installWebHelperWrapper()
        XCTAssertEqual(try Data(contentsOf: real), v1)

        // A Steam update drops a new helper over the wrapper.
        let v2 = Data(repeating: 2, count: WebHelperWrapper.executable.count + 2000)
        try v2.write(to: helper)
        try steam.installWebHelperWrapper()
        XCTAssertEqual(steam.isWebHelperWrapped, true)
        XCTAssertEqual(try Data(contentsOf: real), v2)
        XCTAssertEqual(try Data(contentsOf: helper).count, v2.count)
    }

    func testOlderWrapperIsReplacedInPlaceNotKeptAsTheRealHelper() throws {
        let fm = FileManager.default
        let bottle = try store.create("games")
        let steam = Steam(runner: WineRunner(engine: Engine(root: URL(fileURLWithPath: "/engine")), bottle: bottle))
        let helper = steam.webHelperDirectory.appendingPathComponent("steamwebhelper.exe")
        let real = steam.webHelperDirectory.appendingPathComponent("steamwebhelper_real.exe")
        try fm.createDirectory(at: steam.webHelperDirectory, withIntermediateDirectories: true)

        // An older wrapper build: different bytes, but it still names the real helper.
        var old = Data([0x4D, 0x5A, 9, 9])
        old.append("steamwebhelper_real.exe".data(using: .utf16LittleEndian)!)
        old.append(Data(count: WebHelperWrapper.executable.count + 500))
        let original = Data(repeating: 1, count: old.count)
        try old.write(to: helper)
        try original.write(to: real)

        try steam.installWebHelperWrapper()
        XCTAssertEqual(steam.isWebHelperWrapped, true)
        XCTAssertEqual(try Data(contentsOf: real), original)
        XCTAssertEqual(try Data(contentsOf: helper).count, old.count)
    }

    func testWebHelperWrapperIsAWindowsExecutable() {
        XCTAssertEqual(Array(WebHelperWrapper.executable.prefix(2)), [0x4D, 0x5A])
    }
}

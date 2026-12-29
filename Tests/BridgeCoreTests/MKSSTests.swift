import XCTest
@testable import BridgeCore

final class MKSSTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    let site: [UInt8] = [0x74, 0x06, 0x48, 0x8b, 0x01, 0xff, 0x50, 0x10]
    func patches(_ offsets: [Int]) -> [BytePatch] {
        offsets.map { BytePatch(offset: $0, original: site, replacement: [0xeb]) }
    }

    func exe(_ offsets: [Int], size: Int = 64) throws -> URL {
        var data = Data(repeating: 0x90, count: size)
        for o in offsets { data.replaceSubrange(o..<o + site.count, with: site) }
        let url = dir.appendingPathComponent("Game.exe")
        try data.write(to: url)
        return url
    }

    func testPatchesAllSitesAndKeepsTheOriginal() throws {
        let url = try exe([4, 30])
        let original = try Data(contentsOf: url)
        XCTAssertEqual(try BytePatch.apply(patches([4, 30]), to: url), 2)
        let data = try Data(contentsOf: url)
        XCTAssertEqual(data[4], 0xeb)
        XCTAssertEqual(data[30], 0xeb)
        XCTAssertEqual(data[5], 0x06)
        XCTAssertEqual(try Data(contentsOf: url.appendingPathExtension("bridge-original")), original)
    }

    func testPatchingTwiceChangesNothing() throws {
        let url = try exe([4])
        try BytePatch.apply(patches([4]), to: url)
        let once = try Data(contentsOf: url)
        XCTAssertEqual(try BytePatch.apply(patches([4]), to: url), 0)
        XCTAssertEqual(try Data(contentsOf: url), once)
    }

    func testUnknownGameVersionIsLeftUntouched() throws {
        let url = try exe([4])  // the second site is missing
        let before = try Data(contentsOf: url)
        XCTAssertThrowsError(try BytePatch.apply(patches([4, 30]), to: url))
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.appendingPathExtension("bridge-original").path))
    }

    func testIniReplacesExistingKeyCaseInsensitively() {
        let text = "[General]\nsLanguage=ENGLISH\n\n[Display]\nbenableautodynamicresolution=0\nfX=1\n"
        let out = IniFile.setting("bEnableAutoDynamicResolution", to: "1", in: "display", of: text)
        XCTAssertEqual(out, "[General]\nsLanguage=ENGLISH\n\n[Display]\nbEnableAutoDynamicResolution=1\nfX=1\n")
    }

    func testIniAddsKeyAtEndOfSectionBeforeBlankLines() {
        let text = "[Display]\nfX=1\n\n[Audio]\nfY=2\n"
        let out = IniFile.setting("bNew", to: "1", in: "Display", of: text)
        XCTAssertEqual(out, "[Display]\nfX=1\nbNew=1\n\n[Audio]\nfY=2\n")
    }

    func testIniAddsMissingSectionAndKeepsCRLF() {
        let out = IniFile.setting("bNew", to: "1", in: "Display", of: "[General]\r\na=1\r\n")
        XCTAssertEqual(out, "[General]\r\na=1\r\n\r\n[Display]\r\nbNew=1\r\n")
    }

    func testApplyWritesGameFilesForSkyrim() throws {
        let bottle = Bottle(name: "t", url: dir, config: BottleConfig(graphics: .dxmt))
        let mkss = MKSS(bottle: bottle)
        let profile = GameProfile.skyrimSE
        let game = mkss.gameFolder(profile)
        try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
        var data = Data(repeating: 0x90, count: 0x100f300)
        for p in profile.patches { data.replaceSubrange(p.offset..<p.offset + p.original.count, with: p.original) }
        try data.write(to: game.appendingPathComponent(profile.executable))
        let settings = bottle.driveC.appendingPathComponent("users/crossover/Documents/My Games/Skyrim Special Edition")
        try FileManager.default.createDirectory(at: settings, withIntermediateDirectories: true)
        try "[General]\nsLanguage=ENGLISH\n".write(to: settings.appendingPathComponent("Skyrim.ini"), atomically: true, encoding: .utf8)

        XCTAssertEqual(try mkss.apply(profile).count, 4)
        XCTAssertEqual(mkss.patchState(profile), .patched)
        XCTAssertEqual(try String(contentsOf: settings.appendingPathComponent("Skyrim.ini"), encoding: .utf8),
                       "[General]\nsLanguage=ENGLISH\nsIntroSequence=1\n")
        XCTAssertEqual(try String(contentsOf: game.appendingPathComponent("dxmt.conf"), encoding: .utf8),
                       "# Written by Bridge MKSS. Read by DXMT when the game starts.\nd3d11.preferredMaxFrameRate = 60\n")
        XCTAssertEqual(try mkss.apply(profile), [])
    }

    /// A fresh install has no settings files yet: the menu fix must work anyway,
    /// and picture quality must stay the player's choice.
    func testPalworldMemorySettingsAreWrittenAtEveryStart() throws {
        let bottle = Bottle(name: "t", url: dir, config: BottleConfig(graphics: .d3dmetal))
        let mkss = MKSS(bottle: bottle)
        XCTAssertEqual(try mkss.applyEveryStart(.palworld), [], "nothing to do before the first start")
        let config = bottle.driveC.appendingPathComponent("users/crossover/AppData/Local/Pal/Saved/Config/Windows")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        let ini = config.appendingPathComponent("Engine.ini")
        try "[Core.System]\r\nPaths=x\r\n\r\n[SystemSettings]\r\nr.FilmGrain=0\r\n".write(to: ini, atomically: true, encoding: .utf8)
        XCTAssertEqual(try mkss.applyEveryStart(.palworld).count, 1)
        let text = try String(contentsOf: ini, encoding: .utf8)
        XCTAssertEqual(IniFile.value(of: "d3d12.PoolAllocator.ReadOnlyTextureVRAMPoolSize", in: "SystemSettings", of: text), "60")
        XCTAssertEqual(IniFile.value(of: "RHI.TransientAllocator.MinimumHeapSize", in: "SystemSettings", of: text), "60")
        XCTAssertEqual(IniFile.value(of: "r.FilmGrain", in: "SystemSettings", of: text), "0")
        XCTAssertTrue(text.hasPrefix("[Core.System]\r\nPaths=x\r\n"))
        XCTAssertEqual(try mkss.applyEveryStart(.palworld), [], "second start changes nothing")
        XCTAssertEqual(try mkss.applyEveryStart(.skyrimSE), [])

        let changed = IniFile.setting("RHI.TransientAllocator.MinimumHeapSize", to: "96", in: "SystemSettings", of: text)
        try IniFile.write(changed, to: ini)
        XCTAssertEqual(try mkss.restore(.palworld).count, 1)
        let restored = try String(contentsOf: ini, encoding: .utf8)
        XCTAssertNil(IniFile.value(of: "d3d12.PoolAllocator.ReadOnlyTextureVRAMPoolSize", in: "SystemSettings", of: restored))
        XCTAssertEqual(IniFile.value(of: "RHI.TransientAllocator.MinimumHeapSize", in: "SystemSettings", of: restored), "96",
                       "the player's own value stays")
        XCTAssertEqual(IniFile.value(of: "r.FilmGrain", in: "SystemSettings", of: restored), "0")
    }

    func testWindowsFilesAreFinishedAfterACutOffSetup() throws {
        let bottle = Bottle(name: "t", url: dir, config: BottleConfig(graphics: .dxmt))
        let setup = EngineBootstrap()
        try FileManager.default.createDirectory(
            at: bottle.driveC.appendingPathComponent("windows/system32"), withIntermediateDirectories: true)
        XCTAssertTrue(setup.needsWindowsFiles(bottle), "the folder alone does not mean setup finished")
        try Data().write(to: EngineBootstrap.windowsReadyMarker(in: bottle))
        XCTAssertFalse(setup.needsWindowsFiles(bottle))
    }

    func testSkyrimFirstStartAndPictureQuality() throws {
        let bottle = Bottle(name: "t", url: dir, config: BottleConfig(graphics: .d3dmetal))
        let mkss = MKSS(bottle: bottle)
        let profile = GameProfile.skyrimSE
        let game = mkss.gameFolder(profile)
        let user = bottle.driveC.appendingPathComponent("users/crossover")
        for folder in [game, user] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        var data = Data(repeating: 0x90, count: 0x100f300)
        for p in profile.patches { data.replaceSubrange(p.offset..<p.offset + p.original.count, with: p.original) }
        try data.write(to: game.appendingPathComponent(profile.executable))
        try "[General]\r\nsLanguage=ENGLISH\r\n".write(
            to: game.appendingPathComponent("Skyrim_Default.ini"), atomically: true, encoding: .utf8)

        try mkss.apply(profile)
        let settings = user.appendingPathComponent("Documents/My Games/Skyrim Special Edition")
        XCTAssertEqual(try String(contentsOf: game.appendingPathComponent("Skyrim_Default.ini"), encoding: .utf8),
                       "[General]\r\nsLanguage=ENGLISH\r\nsIntroSequence=1\r\n")
        XCTAssertEqual(try String(contentsOf: settings.appendingPathComponent("Skyrim.ini"), encoding: .utf8),
                       "[General]\r\nsLanguage=ENGLISH\r\nsIntroSequence=1\r\n")
        XCTAssertEqual(mkss.activeVariant(of: profile)?.id, "medium")

        // Settings that are already there belong to the player.
        let prefs = settings.appendingPathComponent("SkyrimPrefs.ini")
        let own = "[Display]\r\niShadowMapResolution=4096\r\niSize W=1710\r\n"
        try own.write(to: prefs, atomically: true, encoding: .utf8)
        XCTAssertEqual(try mkss.apply(profile), [])
        XCTAssertEqual(try String(contentsOf: prefs, encoding: .utf8), own)
        XCTAssertNil(mkss.activeVariant(of: profile))
        for id in ["medium", "ultra", "high"] {
            try mkss.apply(profile, variantID: id)
            XCTAssertEqual(mkss.activeVariant(of: profile)?.id, id)
        }
        XCTAssertEqual(try mkss.apply(profile), [])
        XCTAssertEqual(mkss.activeVariant(of: profile)?.id, "high")
        XCTAssertTrue(try String(contentsOf: prefs, encoding: .utf8).contains("iSize W=1710"))
    }
}

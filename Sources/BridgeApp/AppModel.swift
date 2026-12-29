import AppKit
import AVFoundation
import BridgeCore
import Foundation
import UniformTypeIdentifiers

/// In-memory artwork cache so SwiftUI never re-decodes Steam JPEGs from disk on every view update.
final class ArtworkCache {
    static let shared = ArtworkCache()
    private let cache = NSCache<NSURL, NSImage>()

    private init() {
        cache.countLimit = 96
    }

    func image(for url: URL) -> NSImage? {
        let key = url as NSURL
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let img = NSImage(contentsOf: url) else { return nil }
        cache.setObject(img, forKey: key)
        return img
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var language: AppLanguage = AppLanguage.load() {
        didSet {
            if language != oldValue {
                language.save()
                L10n.override = language
                objectWillChange.send()
            }
        }
    }

    @Published var bottle: Bottle?
    /// Strictly games that actually exist on this Mac (Steam installed, Epic installed, Custom .exe).
    @Published var installedGames: [LibraryGame] = []
    @Published var selectedGameID: String? {
        didSet {
            if selectedGameID != oldValue {
                syncControlsForSelectedGame()
            }
        }
    }
    @Published var searchQuery: String = ""

    @Published var selectedPresetID: String = ""
    @Published var presetsUnlocked: Bool = false
    @Published var vsyncAvailable: Bool = false
    @Published var vsyncEnabled: Bool = false
    @Published var showFPS: Bool = false
    @Published var metalFXEnabled: Bool = false
    @Published var canToggleMetalFX: Bool = false
    /// The selected game's own Unreal options, when it has them.
    @Published var unreal: UnrealSettings?
    /// The selected game is an Unreal game that has not written its settings yet.
    @Published var unrealNeedsFirstLaunch = false
    @Published var selectedGameHasUpscaler = false
    @Published var hotCornersInUse = false
    @Published var pauseHotCorners = false
    @Published var isRosettaInstalled: Bool = EngineBootstrap.isRosettaInstalled()
    @Published var isSteamSessionOpen: Bool = false
    @Published var busyMessage: String?
    @Published var toastMessage: String?
    @Published var error: String? {
        didSet { if error == nil { canRepairEngine = false } }
    }
    /// The current error is a missing engine, which setup can download again.
    @Published var canRepairEngine = false

    private let store = BottleStore.default()
    private let graphics = GraphicsInstaller.default()
    private let recipeStore = GameRecipeStore.shared
    private let customStore = CustomGameStore.default()
    private let epicLibrary = EpicLibrary()

    private var reloadGeneration: UInt64 = 0
    private var unrealProjects: [String: AutoOptimizer.Analysis] = [:]
    private var steamPollTask: Task<Void, Never>?
    private var userCancelledSteam = false

    private var setupStep: EngineBootstrap.SetupStep?

    init() {
        L10n.override = language
    }

    var selectedGame: LibraryGame? {
        installedGames.first { $0.id == selectedGameID }
    }

    var availablePresets: [RecipePreset] {
        selectedGame?.recipe?.presets ?? []
    }

    var filteredInstalled: [LibraryGame] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return installedGames }
        return installedGames.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    var isSteamInstalled: Bool {
        guard let bottle else { return false }
        return Steam.isInstalled(in: bottle)
    }

    var isSteamUpdatedOnce: Bool {
        guard let bottle else { return false }
        let helper = bottle.driveC.appendingPathComponent("Program Files (x86)/Steam/bin/cef/cef.win64/steamwebhelper.exe")
        return FileManager.default.fileExists(atPath: helper.path)
    }

    var hasAnyPlayableLibrary: Bool {
        isSteamInstalled || !installedGames.isEmpty
    }

    var saveFolderURL: URL? {
        guard let bottle,
              let steamGame = selectedGame?.steamGame,
              let savePath = steamGame.recipe?.savePath
        else { return nil }
        return recipeStore.resolveDirectory(for: savePath, in: bottle, appID: steamGame.appID)
    }

    private struct ReloadSnapshot: @unchecked Sendable {
        let bottle: Bottle?
        let installed: [LibraryGame]
        let showFPS: Bool
        let metalFXEnabled: Bool
        let canToggleMetalFX: Bool
        let rosettaInstalled: Bool
        let steamRunning: Bool
        let hotCornersInUse: Bool
    }

    func reload() {
        reloadGeneration &+= 1
        let gen = reloadGeneration
        let store = self.store
        let recipeStore = self.recipeStore
        let customStore = self.customStore
        let epicLibrary = self.epicLibrary

        Task.detached(priority: .userInitiated) {
            do {
                let bottles = try store.list()
                let primary = bottles.first(where: { $0.name == "steam" })
                    ?? bottles.first(where: { Steam.isInstalled(in: $0) })
                    ?? bottles.first

                var installed: [LibraryGame] = []
                var showFPS = false
                var metalFXEnabled = false
                var canToggleMetalFX = false

                if let primary {
                    let steamLib = SteamLibrary(bottle: primary, recipeStore: recipeStore)
                    installed.append(contentsOf: steamLib.installedGames().map(LibraryGame.init))

                    showFPS = primary.config.environment["MTL_HUD_ENABLED"] == "1"
                    metalFXEnabled = primary.config.metalFX
                    canToggleMetalFX = (try? GraphicsInstaller.validateMetalFX(for: BottleConfig(
                        graphics: primary.config.graphics,
                        engine: primary.config.engine,
                        metalFX: true
                    ))) != nil
                }

                installed.append(contentsOf: epicLibrary.installedGames().map { LibraryGame($0) })
                installed.append(contentsOf: customStore.list().map { LibraryGame($0) })

                let snapshot = ReloadSnapshot(
                    bottle: primary,
                    installed: installed,
                    showFPS: showFPS,
                    metalFXEnabled: metalFXEnabled,
                    canToggleMetalFX: canToggleMetalFX,
                    rosettaInstalled: EngineBootstrap.isRosettaInstalled(),
                    steamRunning: primary.map { SteamThrottle(bottle: $0).isSteamRunning() } ?? false,
                    hotCornersInUse: HotCorners().isInUse
                )

                await MainActor.run {
                    guard gen == self.reloadGeneration else { return }
                    self.bottle = snapshot.bottle
                    self.installedGames = snapshot.installed
                    self.showFPS = snapshot.showFPS
                    self.metalFXEnabled = snapshot.metalFXEnabled
                    self.canToggleMetalFX = snapshot.canToggleMetalFX
                    self.isRosettaInstalled = snapshot.rosettaInstalled
                    self.hotCornersInUse = snapshot.hotCornersInUse
                    self.pauseHotCorners = snapshot.bottle?.config.pauseHotCorners ?? false
                    // Steam may have been open since before Bridge was, for example
                    // after a game. Offer to close it instead of to open it.
                    if self.busyMessage == nil { self.isSteamSessionOpen = snapshot.steamRunning }

                    if self.selectedGameID == nil || !snapshot.installed.contains(where: { $0.id == self.selectedGameID }) {
                        self.selectedGameID = snapshot.installed.first?.id
                    }
                    self.syncControlsForSelectedGame()
                }
            } catch {
                await MainActor.run {
                    guard gen == self.reloadGeneration else { return }
                    self.error = self.friendlyError(error)
                }
            }
        }
    }

    /// Shows a message if the last game closed right after it started. The note
    /// is written a few seconds after the game ends, so keep looking for a while.
    func checkForQuickExit() {
        let store = self.store
        Task {
            for _ in 0..<10 {
                for bottle in (try? store.list()) ?? [] {
                    guard let game = QuickExit(bottle: bottle).take() else { continue }
                    if self.error == nil { self.error = L10n.closedQuickly(game) }
                    return
                }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    /// Puts hot corners back if the last game ended without doing it.
    func restoreHotCornersIfLeftPaused() {
        let store = self.store
        Task.detached {
            let corners = HotCorners()
            guard corners.isPaused else { return }
            let playing = ((try? store.list()) ?? []).contains { SteamThrottle(bottle: $0).hasRunningGame() }
            if !playing { corners.restore() }
        }
    }

    /// Reads the options that every Unreal game keeps in the same place.
    private func syncUnrealSettings() {
        guard let bottle, let game = selectedGame else {
            unreal = nil
            unrealNeedsFirstLaunch = false
            selectedGameHasUpscaler = false
            return
        }
        func show(_ analysis: AutoOptimizer.Analysis?) {
            selectedGameHasUpscaler = game.recipe?.metalFX ?? false || analysis?.hasDLSS ?? false
            let project = analysis?.unrealProjectName
            unreal = project.flatMap { UnrealSettings(project: $0, in: bottle) }
            unrealNeedsFirstLaunch = project != nil && unreal == nil
        }
        if let known = unrealProjects[game.id] { return show(known) }
        show(nil)
        let id = game.id
        Task.detached {
            guard let location = game.installLocation(in: bottle) else { return }
            let analysis = AutoOptimizer.analyze(path: location)
            await MainActor.run {
                self.unrealProjects[id] = analysis
                if self.selectedGameID == id { self.syncUnrealSettings() }
            }
        }
    }

    private func syncControlsForSelectedGame() {
        syncUnrealSettings()
        defer {
            if !vsyncAvailable, let own = unreal?.vsync {
                vsyncAvailable = true
                vsyncEnabled = own
            }
            // The switch shows what the next start will really do.
            if let bottle, selectedGame?.recipe == nil, selectedGameHasUpscaler,
               canToggleMetalFX, bottle.config.autoMetalFX {
                metalFXEnabled = true
            } else {
                metalFXEnabled = bottle?.config.metalFX ?? false
            }
        }
        guard let bottle, let steamGame = selectedGame?.steamGame, let recipe = steamGame.recipe else {
            selectedPresetID = ""
            presetsUnlocked = false
            vsyncAvailable = false
            vsyncEnabled = false
            return
        }
        let library = SteamLibrary(bottle: bottle, recipeStore: recipeStore)
        presetsUnlocked = library.hasSettingsFiles(for: recipe)
        selectedPresetID = presetsUnlocked ? (library.activePresetID(for: recipe) ?? "") : ""
        if recipe.vsyncSetting != nil, let current = recipeStore.readVSync(for: recipe, in: bottle) {
            vsyncAvailable = true
            vsyncEnabled = current
        } else {
            vsyncAvailable = false
            vsyncEnabled = false
        }
    }

    private func friendlyError(_ err: Error) -> String {
        if let mkssErr = err as? MKSS.MKSSError {
            switch mkssErr {
            case .settingsNotFound:
                return L10n.launchSettingsFirst
            case .gameRunning:
                return L10n.quitGameBeforeEditing
            case .utf16Unsupported:
                return L10n.utf16Settings
            default:
                return "\(mkssErr)"
            }
        }
        if let install = err as? GraphicsInstaller.InstallError {
            switch install {
            case .checksumMismatch: return L10n.checksumError
            case .downloadFailed: return L10n.networkError
            case .notEnoughDiskSpace(let gb): return L10n.diskFull(gb)
            case .inUse: return L10n.stopSteamBeforeSwitching
            default: break
            }
        }
        if case Steam.SteamError.stillClosing = err { return L10n.steamStillClosing }
        return L10n.withDetails(L10n.unexpectedError, "\(err)")
    }

    // MARK: - Recipe-Driven Player Controls

    func setPreset(_ presetID: String) {
        guard let bottle,
              presetsUnlocked,
              let recipe = selectedGame?.recipe,
              let preset = recipe.presets.first(where: { $0.id == presetID }),
              presetID != selectedPresetID
        else { return }

        selectedPresetID = presetID
        let store = self.store
        let recipeStore = self.recipeStore
        busyMessage = L10n.applyingSettings

        Task.detached {
            var failure: Error?
            do {
                var loaded = try store.load(bottle.name)
                try recipeStore.applyPreset(preset, for: recipe, in: loaded)
                loaded.config.selectedPresets[recipe.id] = preset.id
                try store.save(loaded)
            } catch {
                failure = error
            }
            await MainActor.run { [failure] in
                self.busyMessage = nil
                if let failure { self.error = self.friendlyError(failure) }
                self.reload()
            }
        }
    }

    /// Changes the game's own option file. Games rewrite it when they close, so
    /// a change made while one runs would be lost.
    private func editUnreal(_ edit: (inout UnrealSettings) throws -> Void) {
        guard let bottle, let game = selectedGame, var settings = unreal else { return }
        do {
            guard !SteamThrottle(bottle: bottle).hasRunningGame() else { throw MKSS.MKSSError.gameRunning(game.name) }
            try edit(&settings)
            unreal = settings
            // The game no longer matches the preset it was on.
            if let recipe = game.recipe, !recipe.presets.isEmpty {
                var updated = try store.load(bottle.name)
                updated.config.selectedPresets[recipe.id] = SteamLibrary.ownSettings
                try store.save(updated)
                self.bottle = updated
                selectedPresetID = ""
            }
        } catch {
            self.error = friendlyError(error)
            syncUnrealSettings()
        }
    }

    func setQuality(_ option: UnrealSettings.Option, to level: Int) {
        editUnreal { try $0.set(option, to: level) }
    }

    func setOverallQuality(_ level: Int) {
        editUnreal { try $0.setAll(to: level) }
    }

    func setPauseHotCorners(_ enabled: Bool) {
        guard let bottle else { return }
        pauseHotCorners = enabled
        do {
            var updated = try store.load(bottle.name)
            updated.config.pauseHotCorners = enabled
            try store.save(updated)
            self.bottle = updated
        } catch {
            self.error = friendlyError(error)
            reload()
        }
    }

    func setVSync(_ enabled: Bool) {
        guard enabled != vsyncEnabled else { return }
        guard let bottle, let recipe = selectedGame?.recipe, recipe.vsyncSetting != nil else {
            editUnreal { try $0.setVSync(enabled) }
            vsyncEnabled = unreal?.vsync ?? false
            return
        }
        vsyncEnabled = enabled
        do {
            try recipeStore.writeVSync(enabled, for: recipe, in: bottle)
        } catch {
            self.error = friendlyError(error)
            reload()
        }
    }

    func setShowFPS(_ enabled: Bool) {
        guard let bottle, enabled != showFPS else { return }
        showFPS = enabled
        do {
            var updated = try store.load(bottle.name)
            updated.config.environment["MTL_HUD_ENABLED"] = enabled ? "1" : nil
            // Keep MTL_HUD_LOG_ENABLED off by default so FPS HUD does not write multi-MB logs.
            updated.config.environment["MTL_HUD_LOG_ENABLED"] = nil
            try store.save(updated)
            self.bottle = updated
        } catch {
            self.error = friendlyError(error)
            reload()
        }
    }

    // MARK: - Settings & Rescue Controls

    func setMetalFX(_ enabled: Bool) {
        guard let bottle, enabled != metalFXEnabled else { return }
        metalFXEnabled = enabled
        let store = self.store
        let graphics = self.graphics
        busyMessage = L10n.applyingSettings
        Task.detached {
            var failure: Error?
            do {
                var updated = try store.load(bottle.name)
                updated.config.metalFX = enabled
                updated.config.autoMetalFX = false
                if enabled {
                    try GraphicsInstaller.validateMetalFX(for: updated.config)
                    let base = try graphics.baseEngine(for: updated.config.engine)
                    let engine = try graphics.install(updated.config.graphics, base: base)
                    try store.save(updated)
                    try graphics.ensureNGXInstalled(in: updated, engine: engine)
                } else {
                    try store.save(updated)
                }
            } catch {
                failure = error
            }
            await MainActor.run { [failure] in
                self.busyMessage = nil
                if let failure { self.error = self.friendlyError(failure) }
                self.reload()
            }
        }
    }

    func closeSteamGracefully() {
        guard let bottle else { return }
        userCancelledSteam = true
        busyMessage = L10n.closingSteam
        let graphics = self.graphics
        Task.detached {
            var failure: Error?
            do {
                let base = try graphics.baseEngine(for: bottle.config.engine)
                let engine = try graphics.engine(for: bottle.config.graphics, base: base)
                try Steam(runner: WineRunner(engine: engine, bottle: bottle)).quit()
            } catch {
                failure = error
            }
            await MainActor.run { [failure] in
                self.stopSteamPolling()
                self.busyMessage = nil
                if let failure {
                    self.error = self.friendlyError(failure)
                } else {
                    self.isSteamSessionOpen = false
                }
                self.reload()
            }
        }
    }

    func forceQuitGames() {
        guard let bottle else { return }
        userCancelledSteam = true
        let graphics = self.graphics
        Task.detached {
            if let base = try? graphics.baseEngine(for: bottle.config.engine),
               let engine = try? graphics.engine(for: bottle.config.graphics, base: base)
            {
                try? WineRunner(engine: engine, bottle: bottle).shutdown()
            }
            // The programs need a moment to disappear after they are told to stop.
            var stillRunning = true
            for _ in 0..<10 where stillRunning {
                let throttle = SteamThrottle(bottle: bottle)
                stillRunning = throttle.hasRunningGame() || throttle.isSteamRunning()
                if stillRunning { try? await Task.sleep(nanoseconds: 500_000_000) }
            }
            await MainActor.run { [stillRunning] in
                self.stopSteamPolling()
                self.busyMessage = nil
                if stillRunning {
                    self.error = L10n.forceQuitFailed
                } else {
                    self.isSteamSessionOpen = false
                    self.showToast(L10n.forceQuitDoneToast)
                }
                self.reload()
            }
        }
    }

    func openLogsFolder() {
        let dir = activeLogsDirectory(for: bottle)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    // MARK: - Custom .exe Management & Diagnostics

    func addCustomGame() {
        guard let bottle else { return }
        let panel = NSOpenPanel()
        panel.title = L10n.addGame
        panel.message = L10n.chooseExecutablePrompt
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let exeType = UTType(filenameExtension: "exe") {
            panel.allowedContentTypes = [exeType]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let added = try customStore.add(executablePath: url.path, bottleName: bottle.name)
            reload()
            selectedGameID = LibraryGame(added).id
        } catch {
            self.error = friendlyError(error)
        }
    }

    /// Moves the selection along the strip, for the arrow keys.
    func selectNeighbour(_ step: Int) {
        let games = filteredInstalled
        guard let now = games.firstIndex(where: { $0.id == selectedGameID }) else {
            selectedGameID = games.first?.id
            return
        }
        let next = now + step
        if games.indices.contains(next) { selectedGameID = games[next].id }
    }

    func removeCustomGame(_ custom: CustomGame) {
        do {
            _ = try customStore.remove(idOrName: custom.id)
            reload()
        } catch {
            self.error = friendlyError(error)
        }
    }

    func revealInFinder(_ game: LibraryGame) {
        switch game.payload {
        case .custom(let c):
            NSWorkspace.shared.activateFileViewerSelecting([c.executableURL])
        case .epic(let e):
            if let path = e.installPath {
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
            }
        case .steam(let s):
            if let bottle, let dir = SteamLibrary(bottle: bottle).installDirectory(forAppID: s.appID) {
                NSWorkspace.shared.open(dir)
            }
        }
    }

    /// Memory in GB when it is less than large games need.
    var lowMemoryGB: Int? {
        let gb = Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded())
        return gb < 16 ? gb : nil
    }

    func openIssuePage() {
        if let url = URL(string: "https://github.com/P-cy/Bridge/issues/new?template=bug_report.yml") {
            NSWorkspace.shared.open(url)
        }
    }

    func copyDiagnosticsReport() {
        let activeBottle = self.bottle
        let graphics = self.graphics
        let recipeStore = self.recipeStore
        Task.detached {
            let report = DiagnosticsReport.generate(
                bottle: activeBottle,
                installer: graphics,
                recipeStore: recipeStore
            )
            await MainActor.run {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(report, forType: .string)
                self.showToast(L10n.copiedReportToast)
            }
        }
    }

    private func showToast(_ text: String) {
        toastMessage = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self] in
            if self?.toastMessage == text {
                self?.toastMessage = nil
            }
        }
    }

    // MARK: - First-Run Setup & Rosetta Helper

    func installRosetta() {
        busyMessage = L10n.installingRosetta
        Task.detached {
            var failure: String?
            do {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/softwareupdate")
                process.arguments = ["--install-rosetta", "--agree-to-license"]
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    failure = "softwareupdate exited with status \(process.terminationStatus)."
                }
            } catch {
                failure = "\(error)"
            }
            await MainActor.run { [failure] in
                self.busyMessage = nil
                self.isRosettaInstalled = EngineBootstrap.isRosettaInstalled()
                if let failure { self.error = L10n.withDetails(L10n.rosettaFailed, failure) }
                self.reload()
            }
        }
    }

    func installSteam() {
        guard isRosettaInstalled else {
            self.error = L10n.rosettaNeeded
            return
        }
        busyMessage = L10n.settingUpSteam
        AppDelegate.isSettingUp = true
        let store = self.store
        let graphics = self.graphics
        Task.detached {
            var failure: Error?
            do {
                let bootstrap = EngineBootstrap(installer: graphics, store: store)
                GraphicsInstaller.onDownloadProgress = { percent in
                    Task { @MainActor in
                        guard AppDelegate.isSettingUp, let step = self.setupStep else { return }
                        // Unpacking takes a while after the download, so drop the number then.
                        self.busyMessage = percent < 100
                            ? "\(step.localizedMessage(thai: L10n.isThai)) \(percent)%"
                            : L10n.unpacking
                    }
                }
                defer { GraphicsInstaller.onDownloadProgress = nil }
                _ = try bootstrap.setupSteamBottle(onStep: { step in
                    Task { @MainActor in
                        self.setupStep = step
                        // Read the language now, so a switch during setup takes effect.
                        self.busyMessage = step.localizedMessage(thai: L10n.isThai)
                    }
                })
            } catch {
                failure = error
            }
            await MainActor.run { [failure] in
                AppDelegate.isSettingUp = false
                self.setupStep = nil
                self.busyMessage = nil
                if let failure {
                    self.error = self.friendlyError(failure)
                } else {
                    self.showToast(L10n.steamSetupDoneToast)
                }
                self.reload()
            }
        }
    }

    // MARK: - Verified Detached Launch + Auto-Quit (Zero RAM / CPU While Gaming)

    func play(_ game: LibraryGame) {
        guard isRosettaInstalled else {
            self.error = L10n.rosettaNeeded
            return
        }
        switch game.payload {
        case .steam(let steamGame):
            guard let bottle else { return }
            guard verifyEngineReady(for: bottle) else { return }
            launchAndWaitForGame(
                args: ["play", bottle.name, "\(steamGame.appID)"],
                gameName: game.name,
                bottle: bottle,
                isSteamGame: true
            )

        case .epic(let epicGame):
            let targetBottle = (try? store.load("epic")) ?? bottle
            guard let targetBottle, verifyEngineReady(for: targetBottle) else { return }
            launchAndWaitForGame(
                args: ["epic", "launch", targetBottle.name, epicGame.appName],
                gameName: game.name,
                bottle: targetBottle,
                isSteamGame: false
            )

        case .custom(let customGame):
            guard FileManager.default.fileExists(atPath: customGame.executablePath) else {
                self.error = L10n.missingExecutable
                return
            }
            let targetBottle = (try? store.load(customGame.bottleName)) ?? bottle
            if let targetBottle, !verifyEngineReady(for: targetBottle) {
                return
            }
            launchAndWaitForGame(
                args: ["custom", "play", customGame.id],
                gameName: game.name,
                bottle: targetBottle,
                isSteamGame: false
            )
        }
    }

    func openSteam() {
        guard isRosettaInstalled else {
            self.error = L10n.rosettaNeeded
            return
        }
        guard let bottle else { return }
        guard verifyEngineReady(for: bottle) else { return }
        guard let cli = resolveBridgeCLI() else {
            self.error = L10n.missingCLI
            return
        }

        userCancelledSteam = false
        isSteamSessionOpen = true
        busyMessage = isSteamUpdatedOnce ? L10n.steamRunningStatus : L10n.openingSteamFirstTime
        startSteamPolling()

        let bottleName = bottle.name
        let logDir = activeLogsDirectory(for: bottle)
        Task.detached {
            var failure: String?
            do {
                try? FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
                let logFile = logDir.appendingPathComponent("last-launch.log")
                FileManager.default.createFile(atPath: logFile.path, contents: nil)
                let handle = try FileHandle(forWritingTo: logFile)
                defer { try? handle.close() }

                let process = Process()
                process.executableURL = cli
                process.arguments = ["steam", "launch", bottleName]
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = handle
                process.standardError = handle
                try process.run()
                process.waitUntilExit()

                if process.terminationStatus != 0 {
                    let logText = (try? String(contentsOf: logFile, encoding: .utf8))?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let snippet = logText.components(separatedBy: .newlines).suffix(6).joined(separator: "\n")
                    failure = snippet.isEmpty ? "Steam exited with status \(process.terminationStatus)." : snippet
                }
            } catch {
                failure = "\(error)"
            }
            await MainActor.run { [failure] in
                self.stopSteamPolling()
                self.isSteamSessionOpen = false
                self.busyMessage = nil
                if let failure, !self.userCancelledSteam {
                    self.error = L10n.withDetails(L10n.steamFailed, failure)
                }
                self.userCancelledSteam = false
                self.reload()
            }
        }
    }

    private func startSteamPolling() {
        stopSteamPolling()
        steamPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if Task.isCancelled { break }
                await MainActor.run {
                    self?.reload()
                }
            }
        }
    }

    private func stopSteamPolling() {
        steamPollTask?.cancel()
        steamPollTask = nil
    }

    func openSaveFolder() {
        guard let url = saveFolderURL else { return }
        NSWorkspace.shared.open(url)
    }

    private func verifyEngineReady(for bottle: Bottle) -> Bool {
        if let base = try? graphics.baseEngine(for: bottle.config.engine),
           (try? graphics.engine(for: bottle.config.graphics, base: base)) != nil
        {
            return true
        }
        self.error = L10n.missingEngineBeforeLaunch
        canRepairEngine = true
        return false
    }

    private func activeLogsDirectory(for bottle: Bottle?) -> URL {
        if let bottle {
            return bottle.logs
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Bridge/Logs", isDirectory: true)
    }

    private func resolveBridgeCLI() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            candidates.append(execDir.appendingPathComponent("bridge"))
        }
        let home = fm.homeDirectoryForCurrentUser
        candidates.append(home.appendingPathComponent(".local/bin/bridge"))
        candidates.append(URL(fileURLWithPath: "/usr/local/bin/bridge"))
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/bin/bridge"))
        candidates.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/release/bridge"))
        return candidates.first { fm.isExecutableFile(atPath: $0.path) }
    }

    private var askedForMicrophone = false

    /// Launches the game via the embedded `bridge` helper, keeps `Bridge.app` open
    /// displaying "Launching <Game>..." until the game process actually starts (or fails),
    /// and then quits cleanly to 0 MB RAM / 0% CPU during gameplay.
    private func launchAndWaitForGame(
        args: [String],
        gameName: String,
        bottle: Bottle?,
        isSteamGame: Bool
    ) {
        // Steam opens the microphone as it starts and stops until the player
        // answers macOS, sometimes several times over. Bridge asks once, first.
        if !askedForMicrophone,
           Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil,
           AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
        {
            askedForMicrophone = true
            busyMessage = L10n.launchingGame(gameName)
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                Task { @MainActor in
                    self.launchAndWaitForGame(
                        args: args, gameName: gameName, bottle: bottle, isSteamGame: isSteamGame)
                }
            }
            return
        }
        guard let cli = resolveBridgeCLI() else {
            self.error = L10n.missingCLI
            return
        }
        let logDir = activeLogsDirectory(for: bottle)
        let launch: DetachedLaunch
        do {
            launch = try DetachedLaunch(
                cli, arguments: args,
                log: logDir.appendingPathComponent("last-launch.log"),
                statusFile: logDir.appendingPathComponent(".last-launch-status"))
        } catch {
            self.error = friendlyError(error)
            return
        }

        busyMessage = L10n.launchingGame(gameName)
        userCancelledSteam = false
        // Lets the player close Steam from here if the game never appears.
        if isSteamGame { isSteamSessionOpen = true }

        Task.detached {
            // Wait until the launcher ends or the game's process appears. There is
            // no time limit: quitting before the game is there would leave the
            // player with an invisible Steam and no message.
            var tick = 0
            while true {
                try? await Task.sleep(nanoseconds: tick < 90 ? 500_000_000 : 2_000_000_000)
                tick += 1

                if let code = launch.exitStatus() {
                    let log = (try? String(contentsOf: launch.log, encoding: .utf8))?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    await MainActor.run {
                        let cancelled = self.userCancelledSteam
                        self.userCancelledSteam = false
                        self.busyMessage = nil
                        self.isSteamSessionOpen = false
                        if code != 0, !cancelled {
                            let tail = log.components(separatedBy: .newlines).suffix(4).joined(separator: "\n")
                            self.error = tail.isEmpty
                                ? L10n.launchFailedFallback
                                : "\(L10n.launchFailedFallback)\n\n\(L10n.details)\n\(tail)"
                        }
                        self.reload()
                    }
                    return
                }

                if let bottle, tick >= 2, SteamThrottle(bottle: bottle).hasRunningGame() {
                    // Give the game a moment to open its window, then get out of its way.
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    await MainActor.run { self.quitSelfQuietly() }
                    return
                }

                if tick == 90 {
                    await MainActor.run {
                        if self.busyMessage != nil { self.busyMessage = L10n.stillLaunching(gameName) }
                    }
                }
            }
        }
    }

    private func quitSelfQuietly() {
        stopSteamPolling()
        for window in NSApp.windows {
            window.orderOut(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            NSApp.terminate(nil)
        }
    }
}

struct AppError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

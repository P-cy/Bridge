import Foundation

/// Installs and starts the Windows Steam client inside a bottle.
///
/// Games with Steam DRM only start while this client is running in the same
/// bottle, so Steam is the launcher for everything bought there.
public struct Steam {
    /// Valve's official installer. Valve replaces this file in place on every
    /// client release, so it cannot be pinned to a checksum.
    static let installerURL = URL(string: "https://cdn.cloudflare.steamstatic.com/client/installer/SteamSetup.exe")!
    static let windowsPath = #"C:\Program Files (x86)\Steam\Steam.exe"#

    public let runner: WineRunner

    public enum SteamError: Error, CustomStringConvertible {
        case installerFailed(Int32)
        case notInstalled(String)
        case stillClosing

        public var description: String {
            switch self {
            case .installerFailed(let status):
                return "Steam's installer finished with status \(status) but Steam.exe is missing."
            case .stillClosing:
                return "Steam did not close within a minute. It may be finishing a download or a cloud sync."
            case .notInstalled(let bottle):
                return "Steam is not installed in bottle '\(bottle)'. Run: bridge steam install \(bottle)"
            }
        }
    }

    public init(runner: WineRunner) {
        self.runner = runner
    }

    /// Whether Steam.exe exists in the bottle. Needs no engine, so it is cheap to call from UI code.
    public static func isInstalled(in bottle: Bottle) -> Bool {
        FileManager.default.fileExists(
            atPath: bottle.driveC.appendingPathComponent("Program Files (x86)/Steam/Steam.exe").path)
    }

    public var isInstalled: Bool { Self.isInstalled(in: runner.bottle) }

    /// Downloads Valve's installer and runs it silently. Does nothing if Steam is already there.
    public func install() throws {
        if isInstalled { return }
        let cache = runner.bottle.url.appendingPathComponent("bridge-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let installer = cache.appendingPathComponent("SteamSetup.exe")
        try GraphicsInstaller.download(Self.installerURL, to: installer)
        let status = try runner.run(
            [installer.path, "/S"], logFile: runner.bottle.logs.appendingPathComponent("steam-install.log"))
        guard isInstalled else { throw SteamError.installerFailed(status) }
        removeBrokenFontSymlinks()
        try removeAutostart()
    }

    /// Removes legacy macOS font symlinks from `drive_c/windows/Fonts`.
    /// Symlinking macOS system fonts (such as `Arial Bold.ttf` or `.ttc` collections)
    /// into Wine 11 triggers Steam's `Win32Font.cpp:1129` assert dumps; Wine 11's
    /// native macOS font integration already renders Latin and Thai text cleanly.
    public func removeBrokenFontSymlinks(fileManager: FileManager = .default) {
        let fontsDir = runner.bottle.driveC.appendingPathComponent("windows/Fonts", isDirectory: true)
        guard let entries = try? fileManager.contentsOfDirectory(
            at: fontsDir,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        ) else { return }
        for url in entries {
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                try? fileManager.removeItem(at: url)
            }
        }
    }

    /// Clears stale Chromium GPU caches (or the full `htmlcache` folder after a
    /// wrapper install/upgrade) in `AppData/Local/Steam/htmlcache`.
    ///
    /// Why: Chromium's `GrShaderCache` / `GraphiteDawnCache` can become invalid
    /// across wrapper flag changes or unclean exits, causing `steamwebhelper.exe`
    /// to overflow its main-thread stack and hang indefinitely on the 700x440
    /// spinner. Steam login tokens live in `Steam/config/`, not `htmlcache`.
    public func cleanStaleWebHelperCache(fullReset: Bool, fileManager: FileManager = .default) {
        let usersDir = runner.bottle.driveC.appendingPathComponent("users", isDirectory: true)
        guard let users = try? fileManager.contentsOfDirectory(at: usersDir, includingPropertiesForKeys: nil) else {
            return
        }
        let staleItems = ["GrShaderCache", "GraphiteDawnCache", "ShaderCache", "lockfile"]
        for user in users {
            let cache = user.appendingPathComponent("AppData/Local/Steam/htmlcache", isDirectory: true)
            guard fileManager.fileExists(atPath: cache.path) else { continue }
            if fullReset {
                try? fileManager.removeItem(at: cache)
            } else {
                for item in staleItems {
                    let target = cache.appendingPathComponent(item)
                    if fileManager.fileExists(atPath: target.path) {
                        try? fileManager.removeItem(at: target)
                    }
                }
            }
        }
    }

    /// Arguments passed to Steam.exe on every launch.
    ///
    /// Empty: the switches that make Steam's windows draw (on the GPU) are
    /// Chromium switches Steam cannot pass on, so the web-helper wrapper adds them.
    static let launchArguments: [String] = []

    /// Asks a running Steam to close normally and waits for it.
    ///
    /// Use this instead of killing the bottle: after an unclean exit Steam
    /// checksums its files on the next start, restores the original web
    /// helper over our wrapper and has to be started a second time.
    public func quit() throws {
        guard isInstalled else { return }
        // Asking Steam to close starts Steam if only leftovers are running.
        runner.clearStranded()
        guard SteamThrottle(bottle: runner.bottle).isSteamRunning() else { return }
        try runner.run(
            [Self.windowsPath, "-shutdown"], logFile: runner.bottle.logs.appendingPathComponent("steam-quit.log"))
        guard try runner.waitUntilIdle(timeout: 60) else {
            throw SteamError.stillClosing
        }
    }

    /// Steam exits with this status when it restarts itself after an update.
    static let restartStatus: Int32 = 42

    var webHelperDirectory: URL {
        runner.bottle.driveC.appendingPathComponent("Program Files (x86)/Steam/bin/cef/cef.win64")
    }

    private var webHelper: URL { webHelperDirectory.appendingPathComponent("steamwebhelper.exe") }

    /// Whether `steamwebhelper.exe` is currently our wrapper. Nil if Steam has not downloaded a helper yet.
    var isWebHelperWrapped: Bool? {
        guard let current = try? Data(contentsOf: webHelper) else { return nil }
        return current.starts(with: WebHelperWrapper.executable)
    }

    /// Whether `data` is any version of our wrapper: every version names the
    /// real helper it starts, and Steam's own helper never does.
    static func isWrapper(_ data: Data) -> Bool {
        let marker = "steamwebhelper_real.exe".data(using: .utf16LittleEndian)!
        return data.prefix(1 << 16).range(of: marker) != nil
    }

    /// Puts our wrapper in place of `steamwebhelper.exe`, keeping the original
    /// as `steamwebhelper_real.exe`. Without it every Steam window is black
    /// (see Tools/webhelper-wrapper/webhelper_wrapper.c for why).
    ///
    /// The wrapper is padded with zero bytes to the original's exact size:
    /// Steam checks file sizes at startup and re-installs itself if one differs.
    /// Safe to call repeatedly; Steam updates replace the helper, so this runs
    /// before every start.
    func installWebHelperWrapper() throws {
        guard isWebHelperWrapped == false else { return }
        let fm = FileManager.default
        let real = webHelperDirectory.appendingPathComponent("steamwebhelper_real.exe")
        let current = try Data(contentsOf: webHelper)
        let originalSize = current.count
        // A wrapper from an older Bridge must be replaced in place. Treating it
        // as an original would rename it to the "real" helper, and it would
        // then start itself forever.
        if !Self.isWrapper(current) {
            // A fresh original from Steam: it becomes the new real one.
            if fm.fileExists(atPath: real.path) { try fm.removeItem(at: real) }
            try fm.moveItem(at: webHelper, to: real)
        }
        var wrapper = WebHelperWrapper.executable
        if originalSize > wrapper.count {
            wrapper.append(Data(count: originalSize - wrapper.count))
        }
        try wrapper.write(to: webHelper, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: webHelper.path)
        // Reset htmlcache whenever the wrapper is freshly installed or upgraded
        // so stale GPU/ANGLE cache state from a different renderer cannot hang CEF.
        cleanStaleWebHelperCache(fullReset: true)
    }

    /// Steam registers itself to start with Windows. Wine honours that every
    /// time it refreshes a bottle, which would start an unwrapped, windowless
    /// Steam behind our back, so the entry is removed.
    func removeAutostart() throws {
        try runner.run(
            ["reg", "delete", #"HKCU\Software\Microsoft\Windows\CurrentVersion\Run"#, "/v", "Steam", "/f"],
            logFile: runner.bottle.logs.appendingPathComponent("steam-autostart.log"))
    }

    /// Starts Steam and waits until it has really quit.
    /// Output goes to `steam.log` in the bottle's log folder.
    ///
    /// Steam updates itself in stages and restarts after each one. A restarted
    /// Steam would run a freshly downloaded, unwrapped web helper, so after
    /// each restart we stop it, re-install the wrapper and start it ourselves.
    /// Builds Steam arguments for a launch, minimizing Chromium web-helper overhead:
    /// - Direct game launches (`-applaunch`) ALWAYS add `-silent` and `-nofriendsui`
    ///   even when `coolSession` is off, so Steam skips its heavy Store/Library/Friends
    ///   Chromium UI (~1-2 GB RAM, 6-7 extra processes) without touching macOS display scaling.
    /// - Interactive `coolSession` launches add `-nofriendsui` while keeping the Library visible.
    /// Whether Steam already has a saved signed-in account in `config/loginusers.vdf`.
    /// When false, direct `-applaunch` skips `-silent` so the Steam login window can appear.
    public static func hasSignedInAccount(in bottle: Bottle, fileManager: FileManager = .default) -> Bool {
        let vdf = bottle.driveC.appendingPathComponent("Program Files (x86)/Steam/config/loginusers.vdf")
        guard fileManager.fileExists(atPath: vdf.path),
              let text = try? String(contentsOf: vdf, encoding: .utf8)
        else { return false }
        return text.contains("\"MostRecent\"\t\t\"1\"")
            || text.contains("\"AllowAutoLogin\"\t\t\"1\"")
            || text.contains("\"AccountName\"")
    }

    public static func resolvedLaunchArguments(
        extraArguments: [String],
        coolSession: Bool,
        allowSilent: Bool = true
    ) -> [String] {
        var args = Self.launchArguments + extraArguments
        let lower = Set(args.map { $0.lowercased() })
        let isDirectAppLaunch = lower.contains("-applaunch")
        if isDirectAppLaunch || coolSession {
            if !lower.contains("-nofriendsui") {
                args.insert("-nofriendsui", at: 0)
            }
        }
        if isDirectAppLaunch && allowSilent, !lower.contains("-silent") {
            args.insert("-silent", at: 0)
        }
        return args
    }

    /// Steam notes how each game ended. A player who opens a game and quits it
    /// straight away should not be told that it crashed.
    static func lastGameClosedNormally(in bottle: Bottle) -> Bool {
        let log = bottle.driveC.appendingPathComponent("Program Files (x86)/Steam/logs/gameprocess_log.txt")
        guard let data = try? Data(contentsOf: log) else { return false }
        return String(decoding: data.suffix(4096), as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .last { $0.contains("no longer tracking PID") }?
            .hasSuffix("exit code 0") ?? false
    }

    static func launchTicketURL(in bottle: Bottle) -> URL {
        bottle.url.appendingPathComponent(".steam-launch-ticket")
    }

    /// Watches a bottle during a silent `-applaunch` run and gracefully asks Steam
    /// to quit (`Steam.exe -shutdown`) ~9 seconds after the game exits so Steam
    /// Cloud finishes syncing and no invisible Steam process stays stranded.
    private final class GameExitWatcher {
        private let runner: WineRunner
        private let throttle: SteamThrottle
        private let queue = DispatchQueue(label: "local.bridge.steam-autoquit", qos: .utility)
        private var timer: DispatchSourceTimer?
        private var sawGame = false
        private var idleTicksAfterGame = 0
        private let gameName: String
        private var firstSeen = Date()
        private var ticks = 0
        private var triggeredQuit = false
        private var memoryGuard = MemoryGuard()
        /// Written at the start of each launch. If it is no longer ours, the
        /// player has started something else and Steam is theirs to close.
        private let ticket = UUID().uuidString
        private let ticketFile: URL

        init(runner: WineRunner, gameName: String) {
            self.runner = runner
            self.gameName = gameName
            self.ticketFile = Steam.launchTicketURL(in: runner.bottle)
            self.throttle = SteamThrottle(bottle: runner.bottle)
        }

        func start() {
            stop()
            try? ticket.write(to: ticketFile, atomically: true, encoding: .utf8)
            let t = DispatchSource.makeTimerSource(queue: queue)
            QuickExit(bottle: runner.bottle).clear()
            // Earlier sessions stay in the log: after a freeze the player starts
            // the game again, and the interesting lines are the ones before that.
            if MemoryBreakdown.shouldStartAgain(log: memoryLog) {
                FileManager.default.createFile(atPath: memoryLog.path, contents: nil)
            }
            // Look every second until the game appears, so one that crashes at
            // once is still noticed, then every 3 seconds while it runs.
            t.schedule(deadline: .now() + 1.0, repeating: 1.0, leeway: .milliseconds(200))
            t.setEventHandler { [weak self] in
                guard let self, !self.triggeredQuit else { return }
                self.ticks += 1
                if self.sawGame, self.ticks % 3 != 0 { return }
                if self.throttle.hasRunningGame() {
                    if !self.sawGame { self.firstSeen = Date() }
                    if self.idleTicksAfterGame > 0 { QuickExit(bottle: self.runner.bottle).clear() }
                    self.sawGame = true
                    self.idleTicksAfterGame = 0
                    if self.ticks % 30 == 0 { self.noteMemory() }
                } else if self.sawGame {
                    self.idleTicksAfterGame += 1
                    // Two idle looks in a row: a launcher that hands over to the
                    // real game is not mistaken for a crash.
                    if self.idleTicksAfterGame == 2, !Steam.lastGameClosedNormally(in: self.runner.bottle) {
                        QuickExit(bottle: self.runner.bottle)
                            .record(game: self.gameName, ranFor: Date().timeIntervalSince(self.firstSeen) - 4.5)
                    }
                    // Wait ~21s (7 ticks) after game exits so Steam Cloud finishes syncing.
                    if self.idleTicksAfterGame >= 7 {
                        self.triggeredQuit = true
                        self.timer?.cancel()
                        self.timer = nil
                        guard (try? String(contentsOf: self.ticketFile, encoding: .utf8)) == self.ticket else { return }
                        let log = self.runner.bottle.logs.appendingPathComponent("steam-autoquit.log")
                        _ = try? self.runner.run([Steam.windowsPath, "-shutdown"], logFile: log)
                    }
                }
            }
            timer = t
            t.resume()
        }

        /// Adds a line every 30 seconds to `memory.log`: the game's memory and
        /// what it is made of, and how much macOS has swapped out. The first thing to read when a long
        /// session starts to stutter.
        /// Also tells the player when it is time to save and start again.
        private func noteMemory() {
            let largest = ProcessProbe.pids(inPrefix: runner.bottle.url.path)
                .filter { SteamThrottle.isGameProcess(arguments: ProcessProbe.arguments($0)) }
                .compactMap { pid in ProcessProbe.sample(pid).map { (pid: pid, footprint: $0.footprint) } }
                .max { $0.footprint < $1.footprint }
            let footprint = largest?.footprint ?? 0
            let line = "\(ISO8601DateFormatter().string(from: Date())) \(gameName) "
                + "\(footprint >> 20) MB, swap \(SystemProbe.swapUsed() >> 20) MB"
                + (largest.map { MemoryBreakdown.summary(pid: $0.pid) } ?? "") + "\n"
            if memoryGuard.shouldWarn(footprint: footprint, playedFor: Date().timeIntervalSince(firstSeen)) {
                warn(gigabytes: Int((Double(footprint) / 1_073_741_824).rounded()))
            }
            guard let log = FileHandle(forWritingAtPath: memoryLog.path) else { return }
            defer { try? log.close() }
            _ = try? log.seekToEnd()
            try? log.write(contentsOf: Data(line.utf8))
        }

        /// A separate process draws the message: this one is waiting for the game.
        private func warn(gigabytes: Int) {
            guard let bridge = Bundle.main.executableURL else { return }
            let notice = Process()
            notice.executableURL = bridge
            notice.arguments = ["notice", "--", gameName, "\(gigabytes)"]
            try? notice.run()
        }

        private var memoryLog: URL { runner.bottle.logs.appendingPathComponent("memory.log") }

        func stop() {
            timer?.cancel()
            timer = nil
        }

        deinit { stop() }
    }

    @discardableResult
    public func launch(
        extraArguments: [String] = [],
        extraEnvironment: [String: String] = [:],
        coolSession: Bool? = nil,
        autoQuitWhenGameExits: Bool = false,
        gameName: String = "",
        onCoolSessionChanges: (([CoolSession.ActiveChange]) -> Void)? = nil
    ) throws -> Int32 {
        guard isInstalled else { throw SteamError.notInstalled(runner.bottle.name) }
        runner.clearStranded()
        let log = runner.bottle.logs.appendingPathComponent("steam.log")
        let useCool = coolSession ?? runner.bottle.config.coolSession
        let session = useCool ? CoolSession() : nil
        if let session {
            let changes = session.begin()
            if !changes.isEmpty { onCoolSessionChanges?(changes) }
        }
        defer { session?.end() }
        removeBrokenFontSymlinks()
        cleanStaleWebHelperCache(fullReset: false)
        try removeAutostart()
        let monitor = runner.bottle.config.autoThrottleWebHelper
            ? SteamThrottle.AutoMonitor(bottle: runner.bottle)
            : nil
        monitor?.start()
        defer { monitor?.stop() }
        // Opening Steam by hand takes over from a game that has just ended.
        if !autoQuitWhenGameExits {
            try? FileManager.default.removeItem(at: Self.launchTicketURL(in: runner.bottle))
        }
        let exitWatcher = autoQuitWhenGameExits ? GameExitWatcher(runner: runner, gameName: gameName) : nil
        exitWatcher?.start()
        defer { exitWatcher?.stop() }
        let allowSilent = Self.hasSignedInAccount(in: runner.bottle)
        let steamArgs = Self.resolvedLaunchArguments(
            extraArguments: extraArguments,
            coolSession: useCool,
            allowSilent: allowSilent
        )
        var status: Int32 = 0
        for attempt in 0..<6 {
            try installWebHelperWrapper()
            status = try runner.run(
                [Self.windowsPath] + steamArgs,
                extraEnvironment: extraEnvironment,
                logFile: log,
                appendLog: attempt > 0)
            let updated = status == Self.restartStatus || isWebHelperWrapped == false
            guard updated else { break }
            try runner.shutdown()
        }
        try runner.waitUntilIdle()
        return status == Self.restartStatus ? 0 : status
    }
}

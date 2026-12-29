import Foundation

/// Opt-in thermal saver for fanless Macs: demotes ONLY `steamwebhelper_real.exe`
/// processes in a bottle to macOS background QoS/I/O (`taskpolicy -b`), keeping
/// `Steam.exe`, `wineserver`, and child game processes untouched.
///
/// Why: Steam's Chromium web helper can burn 20-55% CPU in the background,
/// stealing ~2-4 W from the shared CPU+GPU thermal envelope on a fanless MacBook Air.
/// Demoting `Steam.exe` itself would propagate background QoS to launched games,
/// so this strictly targets `steamwebhelper_real.exe` (and never `Steam.exe`).
public struct SteamThrottle {
    public let bottle: Bottle

    public init(bottle: Bottle) {
        self.bottle = bottle
    }

    public struct Result: Equatable {
        public let matchedPIDs: [pid_t]
        public let updatedPIDs: [pid_t]
    }

    /// Strict process-argument matcher: matches `steamwebhelper_real.exe` (or
    /// unwrapped `steamwebhelper.exe`), and explicitly refuses `Steam.exe`,
    /// `wineserver`, or any game executable.
    public static func isWebHelperProcess(arguments: [String]) -> Bool {
        let lowerArgs = arguments.map { $0.lowercased() }
        // Never touch wineserver or Steam.exe itself (games inherit Steam's QoS).
        for arg in lowerArgs {
            if arg.hasSuffix("/wineserver") || arg == "wineserver" { return false }
        }
        // Check argv entries (skip env KEY=VALUE entries).
        let commandArgs = lowerArgs.filter { !$0.contains("=") }
        let hasWebHelper = commandArgs.contains { arg in
            arg.hasSuffix("steamwebhelper_real.exe")
                || arg.hasSuffix("\\steamwebhelper_real.exe")
                || arg.hasSuffix("/steamwebhelper_real.exe")
                || arg.hasSuffix("steamwebhelper.exe")
                || arg.hasSuffix("\\steamwebhelper.exe")
                || arg.hasSuffix("/steamwebhelper.exe")
                || arg.hasSuffix("epicwebhelper.exe")
                || arg.hasSuffix("\\epicwebhelper.exe")
                || arg.hasSuffix("/epicwebhelper.exe")
        }
        guard hasWebHelper else { return false }
        // Double check Steam.exe isn't the primary image.
        let isMainSteam = commandArgs.contains { arg in
            arg.hasSuffix("\\steam.exe") || arg.hasSuffix("/steam.exe") || arg == "steam.exe"
        }
        return !isMainSteam
    }

    /// Finds live `steamwebhelper` PIDs belonging exclusively to this bottle.
    public func webHelperPIDs() -> [pid_t] {
        ProcessProbe.pids(inPrefix: bottle.url.path).filter { pid in
            Self.isWebHelperProcess(arguments: ProcessProbe.arguments(pid))
        }
    }

    /// Applies (`throttle == true`) or removes (`throttle == false`) background
    /// policy on live `steamwebhelper` processes in this bottle.
    @discardableResult
    public func setThrottled(_ throttle: Bool) -> Result {
        let pids = webHelperPIDs()
        var updated: [pid_t] = []
        let flag = throttle ? "-b" : "-B"
        for pid in pids {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/taskpolicy")
            process.arguments = [flag, "-p", "\(pid)"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            if (try? process.run()) != nil {
                process.waitUntilExit()
                if process.terminationStatus == 0 {
                    updated.append(pid)
                }
            }
        }
        return Result(matchedPIDs: pids, updatedPIDs: updated)
    }

    private static let nonGameExecutables: Set<String> = [
        "wineserver", "wine", "wine64", "wineloader",
        "services.exe", "winedevice.exe", "plugplay.exe", "rpcss.exe",
        "svchost.exe", "explorer.exe", "conhost.exe", "wineboot.exe",
        "winemenubuilder.exe", "winecfg.exe", "regedit.exe", "tabtip.exe",
        "cmd.exe", "start.exe", "rundll32.exe", "reg.exe", "msiexec.exe", "powershell.exe",
        "dxsetup.exe", "dxwebsetup.exe", "unins000.exe",
        "steam.exe", "steamservice.exe", "steamwebhelper.exe", "steamwebhelper_real.exe",
        "steamerrorreporter.exe", "steamerrorreporter64.exe", "fossilize_replay.exe",
        "epicwebhelper.exe", "gameoverlayui.exe", "crashreportclient.exe",
    ]

    /// Whether a program belongs to Wine, Windows or the Steam client, judged by
    /// where it lives. Steam starts several short helpers before a game. Taking
    /// one of them for the game made Bridge close Steam before the game opened.
    private static func isSystemPath(_ path: String) -> Bool {
        if path.contains("/steamapps/") { return false }
        return path.hasPrefix("./bin/")
            || ["/lib/wine/", "/windows/system32/", "/windows/syswow64/", "/program files (x86)/steam/",
                "/program files/steam/", "/common files/"].contains { path.contains($0) }
    }

    /// True if `arguments` represent a Windows game process (i.e. not Steam
    /// itself, not `steamwebhelper`, not a redistributable installer, and not a Wine daemon).
    public static func isGameProcess(arguments: [String]) -> Bool {
        let cmdArgs = arguments.filter { !$0.contains("=") }
        guard !cmdArgs.isEmpty else { return false }
        for arg in cmdArgs {
            let path = arg.replacingOccurrences(of: "\\", with: "/").lowercased()
            let name = URL(fileURLWithPath: path).lastPathComponent
            if name.hasSuffix(".exe") {
                if isSystemPath(path) { return false }
                if nonGameExecutables.contains(name) { return false }
                if name.hasPrefix("vcredist") || name.hasPrefix("vc_redist") || name.hasPrefix("dotnet") || name.hasPrefix("ndp4") {
                    return false
                }
                return true
            }
        }
        return false
    }

    /// Whether any non-Steam game executable is currently running inside this bottle.
    public func hasRunningGame() -> Bool {
        ProcessProbe.pids(inPrefix: bottle.url.path).contains { pid in
            Self.isGameProcess(arguments: ProcessProbe.arguments(pid))
        }
    }

    /// Whether the Steam client is running inside this bottle.
    public func isSteamRunning() -> Bool {
        ProcessProbe.pids(inPrefix: bottle.url.path).contains { pid in
            ProcessProbe.arguments(pid).prefix { !$0.contains("=") }.contains { arg in
                let lower = arg.lowercased()
                return lower.hasSuffix("\\steam.exe") || lower.hasSuffix("/steam.exe")
            }
        }
    }

    /// Lightweight background monitor (10s interval) that automatically demotes
    /// `steamwebhelper_real.exe` while a game runs in `bottle`, and restores it
    /// once the game exits.
    public final class AutoMonitor {
        private let throttle: SteamThrottle
        private let queue = DispatchQueue(label: "local.bridge.steam-throttle", qos: .utility)
        private var timer: DispatchSourceTimer?
        private var isCurrentlyThrottled = false

        public init(bottle: Bottle) {
            self.throttle = SteamThrottle(bottle: bottle)
        }

        public func start(intervalSeconds: TimeInterval = 10.0) {
            stop()
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + intervalSeconds, repeating: intervalSeconds, leeway: .seconds(2))
            t.setEventHandler { [weak self] in
                guard let self else { return }
                let gameActive = self.throttle.hasRunningGame()
                if gameActive {
                    _ = self.throttle.setThrottled(true)
                    self.isCurrentlyThrottled = true
                } else if self.isCurrentlyThrottled {
                    _ = self.throttle.setThrottled(false)
                    self.isCurrentlyThrottled = false
                }
            }
            timer = t
            t.resume()
        }

        public func stop() {
            timer?.cancel()
            timer = nil
            if isCurrentlyThrottled {
                _ = throttle.setThrottled(false)
                isCurrentlyThrottled = false
            }
        }

        deinit { stop() }
    }
}

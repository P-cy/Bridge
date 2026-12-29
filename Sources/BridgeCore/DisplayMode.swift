import CoreGraphics
import Foundation

/// Controls Wine's macOS display resolution settings so games on Retina
/// MacBook panels (whose native logical points are below 1920x1080, e.g.
/// 1710x1107 on a 15" M3 Air) can select genuine 1920x1080 fullscreen.
///
/// Verified on `cxwine-11.0`:
/// - `Mac Driver\RetinaMode = "Y"` doubles the logical desktop (e.g. 3420x2214)
/// - `X11 Driver\EmulateModeset = "Y"` exposes standard resolutions (including
///   1920x1080) up to that desktop size (Wine's `win32u` reads this key
///   under `X11 Driver` on macOS too.
/// - Both keys are required together to expose 1920x1080 on this Mac.
public struct DisplayMode {
    public enum Preset: String, CaseIterable {
        /// Unlocks 1920x1080 mode selection in Windows games on Retina MacBooks.
        /// Games must use Exclusive Fullscreen at 1920x1080 (not Borderless Desktop).
        case fullHD = "1080p"
        /// Removes both overrides, restoring Wine's default non-Retina logical resolution.
        case `default` = "default"
    }

    public struct State: Equatable {
        public let logicalWidth: Int
        public let logicalHeight: Int
        public let backingScale: Double
        public let retinaMode: Bool?
        public let emulateModeset: Bool?

        public var wineDesktopWidth: Int {
            retinaMode == true ? logicalWidth * Int(max(1, backingScale.rounded())) : logicalWidth
        }

        public var wineDesktopHeight: Int {
            retinaMode == true ? logicalHeight * Int(max(1, backingScale.rounded())) : logicalHeight
        }

        /// Whether Wine exposes 1920x1080 to Windows games on a panel without a
        /// native 1920x1080 hardware mode.
        ///
        /// Matches verified behavior on MacBook Air M3 (1710x1107 @ 2x):
        /// - Native logical mode >= 1920x1080 and exact match isn't required only
        ///   when EmulateModeset is on (or desktop itself is 1920x1080).
        /// - On 1710x1107 panels: requires BOTH `RetinaMode=Y` AND `EmulateModeset=Y`.
        public var offers1080p: Bool {
            DisplayMode.offers1080p(
                logicalWidth: logicalWidth,
                logicalHeight: logicalHeight,
                backingScale: backingScale,
                retinaMode: retinaMode ?? false,
                emulateModeset: emulateModeset ?? false
            )
        }
    }

    /// Pure rule verified across all 4 `(RetinaMode, EmulateModeset)` combinations.
    public static func offers1080p(
        logicalWidth: Int,
        logicalHeight: Int,
        backingScale: Double = 2.0,
        retinaMode: Bool,
        emulateModeset: Bool
    ) -> Bool {
        let scale = retinaMode ? Int(max(1, backingScale.rounded())) : 1
        let desktopW = logicalWidth * scale
        let desktopH = logicalHeight * scale
        if desktopW == 1920 && desktopH == 1080 { return true }
        return emulateModeset && desktopW >= 1920 && desktopH >= 1080
    }

    /// Reads the current main display logical points and Retina backing scale.
    public static func mainDisplayGeometry() -> (width: Int, height: Int, scale: Double) {
        let id = CGMainDisplayID()
        let bounds = CGDisplayBounds(id)
        let width = Int(bounds.width.rounded())
        let height = Int(bounds.height.rounded())
        var scale = 2.0
        if let mode = CGDisplayCopyDisplayMode(id), mode.width > 0 {
            scale = Double(mode.pixelWidth) / Double(mode.width)
        }
        return (width: max(width, 1), height: max(height, 1), scale: max(scale, 1.0))
    }

    /// Reads `RetinaMode` and `EmulateModeset` directly from a bottle's `user.reg`
    /// without starting Wine.
    public static func readRegistry(in bottle: Bottle, fileManager: FileManager = .default) -> (retinaMode: Bool?, emulateModeset: Bool?) {
        let regURL = bottle.url.appendingPathComponent("user.reg")
        guard fileManager.fileExists(atPath: regURL.path),
              let content = try? String(contentsOf: regURL, encoding: .utf8)
        else { return (nil, nil) }
        return parseUserReg(content)
    }

    static func parseUserReg(_ content: String) -> (retinaMode: Bool?, emulateModeset: Bool?) {
        var retina: Bool?
        var emulate: Bool?
        var section = ""
        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("["), let end = line.firstIndex(of: "]") {
                section = String(line[line.index(after: line.startIndex)..<end]).lowercased()
                continue
            }
            if section == #"software\\wine\\mac driver"# {
                if let val = parseQuotedValue(line, key: "RetinaMode") {
                    retina = val.caseInsensitiveCompare("Y") == .orderedSame
                }
            } else if section == #"software\\wine\\x11 driver"# {
                if let val = parseQuotedValue(line, key: "EmulateModeset") {
                    emulate = val.caseInsensitiveCompare("Y") == .orderedSame
                }
            }
        }
        return (retina, emulate)
    }

    private static func parseQuotedValue(_ line: String, key: String) -> String? {
        let prefix = "\"\(key)\"="
        guard line.lowercased().hasPrefix(prefix.lowercased()) else { return nil }
        let rest = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        guard rest.hasPrefix("\""), rest.hasSuffix("\""), rest.count >= 2 else { return nil }
        return String(rest.dropFirst().dropLast())
    }

    /// Full display state for a bottle against the current main macOS display.
    public static func state(for bottle: Bottle) -> State {
        let geom = mainDisplayGeometry()
        let reg = readRegistry(in: bottle)
        return State(
            logicalWidth: geom.width,
            logicalHeight: geom.height,
            backingScale: geom.scale,
            retinaMode: reg.retinaMode,
            emulateModeset: reg.emulateModeset
        )
    }

    /// Applies `1080p` or `default` display preset to a bottle via `reg.exe`.
    public static func apply(_ preset: Preset, to runner: WineRunner) throws {
        let log = runner.bottle.logs.appendingPathComponent("display.log")
        let hadUserApp = hasInteractiveProcess(in: runner.bottle)
        switch preset {
        case .fullHD:
            let s1 = try runner.run(
                ["reg", "add", #"HKCU\Software\Wine\Mac Driver"#, "/v", "RetinaMode", "/t", "REG_SZ", "/d", "Y", "/f"],
                logFile: log)
            let s2 = try runner.run(
                ["reg", "add", #"HKCU\Software\Wine\X11 Driver"#, "/v", "EmulateModeset", "/t", "REG_SZ", "/d", "Y", "/f"],
                logFile: log)
            guard s1 == 0, s2 == 0 else {
                throw GraphicsInstaller.InstallError.commandFailed("reg add", s1 != 0 ? s1 : s2)
            }
        case .default:
            _ = try runner.run(
                ["reg", "delete", #"HKCU\Software\Wine\Mac Driver"#, "/v", "RetinaMode", "/f"],
                logFile: log)
            _ = try runner.run(
                ["reg", "delete", #"HKCU\Software\Wine\X11 Driver"#, "/v", "EmulateModeset", "/f"],
                logFile: log)
        }
        // If no game or store client is running, wait for wineserver to flush
        // user.reg to disk so `bridge display status` immediately reflects the change.
        if !hadUserApp {
            try? runner.waitUntilIdle()
        }
    }

    private static let wineDaemons: Set<String> = [
        "wineserver", "services.exe", "winedevice.exe", "plugplay.exe",
        "rpcss.exe", "svchost.exe", "explorer.exe", "conhost.exe", "wineboot.exe",
    ]

    private static func hasInteractiveProcess(in bottle: Bottle) -> Bool {
        for pid in ProcessProbe.pids(inPrefix: bottle.url.path) {
            let args = ProcessProbe.arguments(pid).filter { !$0.contains("=") }
            guard let first = args.first else { continue }
            let name = URL(fileURLWithPath: first.replacingOccurrences(of: "\\", with: "/")).lastPathComponent.lowercased()
            if name == "wine" || name == "wine64" || name == "wineloader" {
                let target = args.dropFirst().first.map {
                    URL(fileURLWithPath: $0.replacingOccurrences(of: "\\", with: "/")).lastPathComponent.lowercased()
                } ?? ""
                if !target.isEmpty && !wineDaemons.contains(target) { return true }
            } else if !wineDaemons.contains(name) {
                return true
            }
        }
        return false
    }
}

import Foundation

/// Deep system and bottle diagnostics (`bridge doctor --deep [bottle]`).
public struct DoctorFinding: Equatable {
    public enum Severity: String {
        case ok = "OK"
        case info = "INFO"
        case warn = "WARN"
    }
    public let severity: Severity
    public let category: String
    public let message: String
    public let advice: String?

    public init(_ severity: Severity, _ category: String, _ message: String, advice: String? = nil) {
        self.severity = severity
        self.category = category
        self.message = message
        self.advice = advice
    }
}

public struct DoctorReport {
    public let findings: [DoctorFinding]

    public func formatted() -> String {
        findings.map { f in
            var line = "[\(f.severity.rawValue)] \(f.category): \(f.message)"
            if let advice = f.advice { line += "\n       -> \(advice)" }
            return line
        }.joined(separator: "\n")
    }
}

public enum DoctorDiagnostics {
    public static func inspect(
        bottle: Bottle? = nil,
        installer: GraphicsInstaller = .default()
    ) -> DoctorReport {
        var findings: [DoctorFinding] = []

        // 1. OS & Hardware baseline
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let ramGB = Double(SystemProbe.physicalMemory()) / 1_073_741_824.0
        let needsMacOS26 = (bottle?.config.graphics == .d3dmetal && bottle?.config.metalFX == true)
        let osSeverity: DoctorFinding.Severity = (os.majorVersion >= 13 && (!needsMacOS26 || os.majorVersion >= 26)) ? .ok : .warn
        findings.append(DoctorFinding(
            osSeverity,
            "system",
            String(format: "macOS %d.%d.%d, %.0f GB unified memory", os.majorVersion, os.minorVersion, os.patchVersion, ramGB),
            advice: (needsMacOS26 && os.majorVersion < 26) ? "D3DMetal 3.0 MetalFX requires macOS 26 or later." : nil
        ))

        // 2. Engine lines
        for line in EngineLine.allCases {
            if let base = try? installer.baseEngine(for: line) {
                let flags = [
                    base.isARM64Native ? "arm64-fex" : "x86_64-rosetta",
                    base.supportsMSync ? "msync" : "no-msync",
                    base.supportsGameModeExec ? "game-mode-hook" : nil,
                    base.supportsDirectScanout ? "direct-scanout" : nil,
                    base.supportsMouselook ? "mouselook" : nil,
                ].compactMap { $0 }.joined(separator: ", ")
                findings.append(DoctorFinding(.ok, "engine:\(line.rawValue)", "\(base.root.lastPathComponent) (\(flags))"))
            } else if line == .standard {
                findings.append(DoctorFinding(
                    .warn, "engine:standard", "not installed", advice: "Run: bridge setup"))
            }
            // The other lines are optional builds, so their absence is not worth a line.
        }

        // 3. Thermal pressure & memory/swap pressure
        let pressure = SystemProbe.thermalPressure()
        findings.append(DoctorFinding(
            (pressure ?? 0) == 0 ? .ok : .warn,
            "thermal",
            "pressure level \(SystemProbe.thermalLabel(pressure))",
            advice: (pressure ?? 0) > 0 ? "Mac is already warm/throttling before launching a game. Let it cool or close background loads." : nil
        ))

        let swapGB = Double(SystemProbe.swapUsed()) / 1_073_741_824.0
        findings.append(DoctorFinding(
            swapGB < 2.0 ? .ok : .warn,
            "memory",
            String(format: "swap used %.2f GB", swapGB),
            advice: swapGB >= 2.0 ? "High swap before gaming increases stutter on 16 GB unified memory. Close browsers/simulators/IDEs." : nil
        ))

        // 4. Background CPU hogs (steal shared thermal budget on fanless Air)
        let hogs = ProcessProbe.topCPUProcesses(limit: 4, minCPU: 15.0)
        if hogs.isEmpty {
            findings.append(DoctorFinding(.ok, "background", "no heavy background CPU processes (>=15% CPU)"))
        } else {
            let summary = hogs.map { "\($0.command)(\(Int($0.cpuPercent.rounded()))% CPU, \($0.rssMB) MB)" }.joined(separator: ", ")
            findings.append(DoctorFinding(
                .warn,
                "background",
                "active CPU consumers: \(summary)",
                advice: "On a fanless MacBook Air, background CPU work directly steals GPU thermal wattage. Close before gaming/benchmarking."
            ))
        }

        // 5. Shader caches (report only, never clear automatically)
        let caches = SystemProbe.shaderCacheSizes()
        let dxmtMB = Double(caches.dxmtBytes) / 1_048_576.0
        let d3dmMB = Double(caches.d3dmetalBytes) / 1_048_576.0
        findings.append(DoctorFinding(
            .info,
            "shaders",
            String(format: "DXMT cache %.1f MB, D3DMetal cache %.1f MB (kept intact to avoid rebuild stutter)", dxmtMB, d3dmMB)
        ))

        // 6. macOS Game Mode status & Stage Manager edge-bounce check
        if let gm = GameModeBundle.systemStatus() {
            findings.append(DoctorFinding(.info, "game-mode", gm))
        }
        if UserDefaults(suiteName: "com.apple.WindowManager")?.bool(forKey: "GloballyEnabled") == true {
            findings.append(DoctorFinding(
                .warn,
                "stage-manager",
                "Stage Manager is enabled. Moving the mouse to the left screen edge can kick you out of fullscreen games.",
                advice: "Disable Stage Manager in Control Center while gaming, and use the 'direct' engine with 'bridge direct <bottle> on --mouselook Palworld-Win64-Shipping.exe'."
            ))
        }

        // 7. Bottle-specific checks (display 1080p, MetalFX, engine, live processes)
        if let bottle {
            findings.append(contentsOf: inspectBottle(bottle, installer: installer))
        }

        return DoctorReport(findings: findings)
    }

    private static func inspectBottle(_ bottle: Bottle, installer: GraphicsInstaller) -> [DoctorFinding] {
        var out: [DoctorFinding] = []
        let disp = DisplayMode.state(for: bottle)
        let rText = disp.retinaMode.map { $0 ? "Y" : "N" } ?? "unset"
        let eText = disp.emulateModeset.map { $0 ? "Y" : "N" } ?? "unset"
        out.append(DoctorFinding(
            disp.offers1080p ? .ok : .warn,
            "display:\(bottle.name)",
            "panel \(disp.logicalWidth)x\(disp.logicalHeight) @\(Int(disp.backingScale))x, RetinaMode=\(rText), EmulateModeset=\(eText) -> Wine desktop \(disp.wineDesktopWidth)x\(disp.wineDesktopHeight), 1920x1080 offered: \(disp.offers1080p ? "YES" : "NO")",
            advice: disp.offers1080p
                ? "Use Exclusive Fullscreen 1920x1080 in-game (not Borderless Desktop, which renders at \(disp.wineDesktopWidth)x\(disp.wineDesktopHeight))."
                : "Run 'bridge display set \(bottle.name) 1080p' to unlock 1920x1080 mode in games."
        ))

        let metalFXState = bottle.config.metalFX ? "ON" : "off"
        out.append(DoctorFinding(
            bottle.config.metalFX ? .ok : .info,
            "bottle:\(bottle.name)",
            "graphics=\(bottle.config.graphics.rawValue), engine=\(bottle.config.engine.rawValue), metalFX=\(metalFXState), gameMode=\(bottle.config.gameModeExecutables.isEmpty ? "none" : bottle.config.gameModeExecutables.joined(separator: ","))",
            advice: !bottle.config.metalFX && (bottle.config.graphics == .dxmt || bottle.config.graphics == .d3dmetal)
                ? "Run 'bridge metalfx \(bottle.name) on' to enable DLSS-to-MetalFX translation."
                : nil
        ))

        if bottle.config.environment["MTL_HUD_ENABLED"] == "1" && bottle.config.environment["MTL_HUD_LOG_ENABLED"] != "1" {
            out.append(DoctorFinding(
                .info,
                "hud:\(bottle.name)",
                "MTL_HUD_ENABLED=1 is on without MTL_HUD_LOG_ENABLED=1",
                advice: "Turn off outside benchmarks ('bridge hud \(bottle.name) off') or enable full logging with 'bridge bench setup \(bottle.name) on'."
            ))
        }

        // Live processes inside this bottle
        let pids = ProcessProbe.pids(inPrefix: bottle.url.path)
        if pids.isEmpty {
            out.append(DoctorFinding(.info, "live:\(bottle.name)", "no running processes in bottle"))
        } else {
            for pid in pids {
                let args = ProcessProbe.arguments(pid)
                let env = ProcessProbe.environment(from: args)
                let mapped = ProcessProbe.mappedFiles(pid)
                let layer = ProcessProbe.detectedGraphicsLayer(mappedFiles: mapped) ?? "none"
                let rosetta = ProcessProbe.isTranslated(pid) ? "rosetta" : "native"
                let msync = env["WINEMSYNC"] ?? "unset"
                let cxBackend = env["CX_ACTIVE_GRAPHICS_BACKEND"] ?? "unset"
                let mfx = env["D3DM_ENABLE_METALFX"] ?? env["DXMT_ENABLE_NVEXT"] ?? "off"
                let cmd = args.first(where: { !$0.contains("=") }) ?? "pid:\(pid)"
                let label = URL(fileURLWithPath: cmd.replacingOccurrences(of: "\\", with: "/")).lastPathComponent
                let rss = ProcessProbe.sample(pid).map { String(format: "%.0f MB", Double($0.footprint) / 1_048_576.0) } ?? "?"
                out.append(DoctorFinding(
                    .info,
                    "proc:\(pid)",
                    "\(label) [\(rosetta), rss=\(rss), loaded=\(layer), msync=\(msync), cx_backend=\(cxBackend), metalfx=\(mfx)]"
                ))
            }
        }
        return out
    }
}

import Foundation

/// Builds a privacy-redacted Markdown diagnostics report ready to paste into
/// GitHub Issues (strips local macOS usernames, full names, home paths,
/// SteamID64s, and private local IP addresses automatically).
public enum DiagnosticsReport {
    private static let commonTechnicalTokens: Set<String> = [
        "mac", "pro", "air", "dev", "app", "user", "root", "admin", "test",
        "steam", "game", "gpu", "cpu", "wine", "log", "bin", "lib", "opt",
    ]

    public static func generate(
        bottle: Bottle? = nil,
        installer: GraphicsInstaller = .default(),
        recipeStore: GameRecipeStore = .shared,
        includeLogTail: Bool = true
    ) -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let ramGB = Int((Double(SystemProbe.physicalMemory()) / 1_073_741_824.0).rounded())
        let chip = hardwareChipModel() ?? "Apple Silicon"
        let doctor = DoctorDiagnostics.inspect(bottle: bottle, installer: installer)

        var lines: [String] = []
        lines.append("### Bridge Diagnostics Report")
        lines.append("")
        lines.append("- **Hardware:** \(chip) (\(ramGB) GB unified memory)")
        lines.append("- **macOS:** \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")
        lines.append("- **Rosetta 2:** \(EngineBootstrap.isRosettaInstalled() ? "installed" : "missing")")
        lines.append("- **Bundled recipes loaded:** \(recipeStore.allRecipes().count)")
        if let bottle {
            lines.append("- **Bottle:** `\(bottle.name)` (`\(bottle.config.graphics.rawValue)`, engine `\(bottle.config.engine.rawValue)`, MetalFX: \(bottle.config.metalFX ? "ON" : "off"))")
        }
        lines.append("")
        lines.append("```text")
        // Which other programs are open is nobody else's business.
        lines.append(DoctorReport(findings: doctor.findings.filter { $0.category != "background" }).formatted())
        lines.append("```")

        if includeLogTail {
            var logSources: [(label: String, url: URL)] = []
            if let bottle {
                // A game added by hand logs to its own file; show the latest one.
                let logs = (try? FileManager.default.contentsOfDirectory(
                    at: bottle.logs, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
                let custom = logs.filter { $0.lastPathComponent.hasPrefix("custom-") }.max {
                    func date(_ url: URL) -> Date {
                        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                    }
                    return date($0) < date($1)
                }
                if let custom { logSources.append((custom.lastPathComponent, custom)) }
                logSources.append(("last-launch.log", bottle.logs.appendingPathComponent("last-launch.log")))
                logSources.append(("steam.log", bottle.logs.appendingPathComponent("steam.log")))
            }
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            logSources.append(("launcher/last-launch.log", support.appendingPathComponent("Bridge/Logs/last-launch.log")))

            var seen = Set<String>()
            for source in logSources where seen.insert(source.url.standardizedFileURL.path).inserted {
                if let tail = readLogTail(source.url, maxLines: 25), !tail.isEmpty {
                    lines.append("")
                    lines.append("<details><summary>Recent log tail (\(source.label))</summary>")
                    lines.append("")
                    lines.append("```text")
                    lines.append(tail)
                    lines.append("```")
                    lines.append("</details>")
                }
            }
        }

        return redact(lines.joined(separator: "\n"))
    }

    /// Removes local macOS usernames, full names, home paths, SteamID64s, and
    /// private LAN IP addresses without corrupting common technical words.
    public static func redact(
        _ input: String,
        username: String = NSUserName(),
        fullName: String = NSFullUserName(),
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> String {
        var out = input
        if !homePath.isEmpty {
            out = out.replacingOccurrences(of: homePath, with: "~")
        }
        if !username.isEmpty, username.count >= 2 {
            out = out.replacingOccurrences(of: "/Users/\(username)", with: "~")
            out = out.replacingOccurrences(of: "users\\\(username)", with: "users\\<user>", options: .caseInsensitive)
            out = out.replacingOccurrences(of: "users/\(username)", with: "users/<user>", options: .caseInsensitive)
            // Only replace bare username occurrences when it cannot collide with common technical words.
            if !commonTechnicalTokens.contains(username.lowercased()) {
                let escaped = NSRegularExpression.escapedPattern(for: username)
                if let regex = try? NSRegularExpression(pattern: "\\b\(escaped)\\b", options: []) {
                    let range = NSRange(out.startIndex..., in: out)
                    out = regex.stringByReplacingMatches(in: out, options: [], range: range, withTemplate: "<user>")
                }
            }
        }
        let trimmedFull = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedFull.count >= 3, !commonTechnicalTokens.contains(trimmedFull.lowercased()) {
            out = out.replacingOccurrences(of: trimmedFull, with: "<user>")
        }
        // Scrub SteamID64s (17 digits starting with 7656119) and private LAN IPv4 addresses.
        if let steamIDRegex = try? NSRegularExpression(pattern: "\\b7656119\\d{10}\\b") {
            let range = NSRange(out.startIndex..., in: out)
            out = steamIDRegex.stringByReplacingMatches(in: out, options: [], range: range, withTemplate: "<steamid>")
        }
        if let lanIPRegex = try? NSRegularExpression(pattern: "\\b(?:192\\.168\\.\\d{1,3}\\.\\d{1,3}|172\\.(?:1[6-9]|2\\d|3[01])\\.\\d{1,3}\\.\\d{1,3}|10\\.\\d{1,3}\\.\\d{1,3}\\.\\d{1,3})\\b") {
            let range = NSRange(out.startIndex..., in: out)
            out = lanIPRegex.stringByReplacingMatches(in: out, options: [], range: range, withTemplate: "<local-ip>")
        }
        return out
    }

    private static func readLogTail(_ url: URL, maxLines: Int) -> String? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        let slice = data.count > 16_384 ? data.suffix(16_384) : data
        let text = String(decoding: slice, as: UTF8.self)
        let allLines = text.components(separatedBy: .newlines).filter { !$0.isEmpty }
        guard !allLines.isEmpty else { return nil }
        return allLines.suffix(maxLines).joined(separator: "\n")
    }

    private static func hardwareChipModel() -> String? {
        var size: size_t = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf)
    }
}

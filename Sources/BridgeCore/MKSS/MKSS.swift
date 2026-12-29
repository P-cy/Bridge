import CoreGraphics
import Foundation

/// MKSS: per-game tuning that gets the most frames, and the steadiest ones,
/// out of the Mac's GPU.
///
/// It does not make the GPU faster. It picks the fastest translation path,
/// fixes game bugs that block that path, keeps frame pacing even and manages
/// safe, reversible per-game configs (`dxmt.conf`, `.ini` edits, launch env).
public struct MKSS {
    public let bottle: Bottle
    let fileManager: FileManager

    /// DXMT keys that exist only in Recall's custom DXMT fork, not stock DXMT.
    static let tunedOnlyDXMTKeys: Set<String> = [
        "d3d11.releaseShaderIR",
        "d3d11.customVideoMemory",
        "d3d11.shaderCompilerThreads",
        "dxgi.presentPacing",
        "dxgi.maxFrameLatency",
    ]

    public init(bottle: Bottle, fileManager: FileManager = .default) {
        self.bottle = bottle
        self.fileManager = fileManager
    }

    public enum MKSSError: Error, CustomStringConvertible {
        case gameNotInstalled(String, URL)
        case settingsNotFound(String)
        case unknownVariant(game: String, variant: String, available: [String])
        case experimentalProfileRequired(String)
        case gameRunning(String)
        case utf16Unsupported(URL)
        case structValueUnsupported(key: String)
        case tunedOnlyDXMTKey(String)

        public var description: String {
            switch self {
            case .gameNotInstalled(let title, let url):
                return "\(title) is not installed in this bottle (looked in \(url.path))."
            case .settingsNotFound(let title):
                return "\(title) has no settings files yet. Start the game once, quit it, then run this again."
            case .unknownVariant(let game, let variant, let available):
                return "Unknown variant '\(variant)' for '\(game)'. Available: \(available.joined(separator: ", "))."
            case .experimentalProfileRequired(let id):
                return "'\(id)' is an unmeasured experimental profile. Re-run with --experimental to apply or launch it."
            case .gameRunning(let exe):
                return "\(exe) is currently running in this bottle. Quit the game before editing its files."
            case .utf16Unsupported(let url):
                return "\(url.lastPathComponent) is encoded as UTF-16 (BOM detected). Refusing to overwrite with Latin-1."
            case .structValueUnsupported(let key):
                return "Refusing to overwrite structured Unreal value for '\(key)' (contains '(...)'). Edit in-game World Settings instead."
            case .tunedOnlyDXMTKey(let key):
                return "DXMT setting '\(key)' requires the tuned engine line, not '\(EngineLine.standard.rawValue)'/'\(EngineLine.core.rawValue)'."
            }
        }
    }

    /// The game's folder, in whichever Steam library it was installed to.
    /// Falls back to the main library when the game is not installed.
    public func gameFolder(_ profile: GameProfile) -> URL {
        if let found = SteamLibrary(bottle: bottle, fileManager: fileManager)
            .installDirectory(forAppID: profile.steamAppID) { return found }
        return bottle.driveC.appendingPathComponent("Program Files (x86)/Steam/steamapps/common")
            .appendingPathComponent(profile.installFolder, isDirectory: true)
    }

    /// Folder inside the bottle holding Bridge-managed `DXMT_CONFIG_FILE` configs.
    public var configsDirectory: URL {
        bottle.url.appendingPathComponent("bridge-configs", isDirectory: true)
    }

    /// Path to a profile's bottle-managed DXMT config file.
    public func managedDXMTConfigURL(for profile: GameProfile) -> URL {
        configsDirectory.appendingPathComponent("\(profile.id).dxmt.conf")
    }

    /// Deduplicated Windows user folders inside `drive_c/users`, resolving
    /// symlinks (such as `crossover -> <user>`) and excluding `Public`.
    func userDirectories() -> [URL] {
        let users = bottle.driveC.appendingPathComponent("users")
        let names = (try? fileManager.contentsOfDirectory(atPath: users.path)) ?? []
        var seen = Set<String>()
        var result: [URL] = []
        // Prefer standard non-stale names first so stale `.fresh-profile` backups lose ties.
        let ordered = names.sorted { a, b in
            let aStale = a.contains("fresh-profile") || a.contains("backup")
            let bStale = b.contains("fresh-profile") || b.contains("backup")
            if aStale != bStale { return !aStale }
            return a < b
        }
        for name in ordered where name != "Public" && !name.hasPrefix(".") {
            let raw = users.appendingPathComponent(name, isDirectory: true)
            let resolved = raw.resolvingSymlinksInPath().standardizedFileURL
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: resolved.path, isDirectory: &isDir), isDir.boolValue else { continue }
            if seen.insert(resolved.path).inserted {
                result.append(resolved)
            }
        }
        return result
    }

    /// Resolves a `SettingsRoot` to an existing directory inside the bottle.
    func settingsDirectory(for root: SettingsRoot, profile: GameProfile) -> URL? {
        switch root {
        case .myGames(let folder):
            return userDirectories().lazy
                .map { $0.appendingPathComponent("Documents/My Games/\(folder)", isDirectory: true) }
                .first { self.fileManager.fileExists(atPath: $0.path) }
        case .localAppData(let subpath):
            return userDirectories().lazy
                .map { $0.appendingPathComponent("AppData/Local/\(subpath)", isDirectory: true) }
                .first { self.fileManager.fileExists(atPath: $0.path) }
        case .gameFolder(let subpath):
            let dir = subpath.isEmpty
                ? gameFolder(profile)
                : gameFolder(profile).appendingPathComponent(subpath, isDirectory: true)
            return fileManager.fileExists(atPath: dir.path) ? dir : nil
        }
    }

    /// `Documents/My Games/<folder>` of whichever Windows user has it.
    func myGamesFolder(_ folder: String) -> URL? {
        userDirectories().lazy
            .map { $0.appendingPathComponent("Documents/My Games/\(folder)", isDirectory: true) }
            .first { self.fileManager.fileExists(atPath: $0.path) }
    }

    static func dxmtConf(_ settings: [(key: String, value: String)], section: String? = nil) -> String {
        var out = "# Written by Bridge MKSS. Read by DXMT when the game starts.\n"
        if let section, !section.isEmpty {
            out += "[\(section)]\n"
        }
        out += settings.map { "\($0.key) = \($0.value)\n" }.joined()
        return out
    }

    static func hasUTF16BOM(_ data: Data) -> Bool {
        guard data.count >= 2 else { return false }
        let b0 = data[data.startIndex], b1 = data[data.startIndex + 1]
        return (b0 == 0xFF && b1 == 0xFE) || (b0 == 0xFE && b1 == 0xFF)
    }

    static func isStructValue(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("(") && trimmed.hasSuffix(")")
    }

    /// Converts a macOS file path to a Wine `Z:\...` path for `DXMT_CONFIG_FILE`.
    public static func wineZPath(for url: URL) -> String {
        "Z:" + url.standardizedFileURL.path.replacingOccurrences(of: "/", with: "\\")
    }

    /// Checks whether the profile's target game executable is running in this bottle.
    func isGameRunning(_ profile: GameProfile) -> Bool {
        let targets = Set([
            URL(fileURLWithPath: profile.executable).lastPathComponent.lowercased(),
            profile.processExecutableName.lowercased(),
        ])
        for pid in ProcessProbe.pids(inPrefix: bottle.url.path) {
            let args = ProcessProbe.arguments(pid)
            for arg in args where !arg.contains("=") {
                let lower = arg.lowercased()
                if targets.contains(where: { lower.hasSuffix($0) }) {
                    return true
                }
            }
        }
        return false
    }

    /// Computes per-game environment variables for launching `profile` with an optional variant.
    public func launchEnvironment(for profile: GameProfile, variant: GameVariant? = nil) -> [String: String] {
        var env: [String: String] = [:]
        if let variant {
            env.merge(variant.environment) { _, new in new }
            if !variant.dxmtSettings.isEmpty {
                env["DXMT_CONFIG_FILE"] = Self.wineZPath(for: managedDXMTConfigURL(for: profile))
            }
            if variant.metalFX {
                switch variant.backend {
                case .d3dmetal: env["D3DM_ENABLE_METALFX"] = "1"
                case .dxmt:     env["DXMT_ENABLE_NVEXT"] = "1"
                case .wined3d, .dxvk: break
                }
            }
        }
        return env
    }

    /// Applies the profile's (and optional variant's) game fixes and settings.
    /// Safe to run again, e.g. after Steam updates or verifies the game.
    /// Returns one line per change made.
    @discardableResult
    public func apply(
        _ profile: GameProfile,
        variantID: String? = nil,
        allowExperimental: Bool = false
    ) throws -> [String] {
        if !profile.isMeasured, !allowExperimental {
            throw MKSSError.experimentalProfileRequired(profile.id)
        }
        let variant: GameVariant?
        if let variantID, !variantID.isEmpty {
            guard let matched = profile.variant(named: variantID) else {
                throw MKSSError.unknownVariant(
                    game: profile.id, variant: variantID, available: profile.variants.map(\.id))
            }
            variant = matched
        } else {
            // A game with settings of its own needs only those to run. Its
            // variants are picture quality, which is the player's to choose.
            variant = profile.iniEdits.isEmpty ? profile.variants.first : nil
        }

        if isGameRunning(profile) {
            throw MKSSError.gameRunning(profile.processExecutableName)
        }

        let folder = gameFolder(profile)
        let exe = folder.appendingPathComponent(profile.executable)
        guard fileManager.fileExists(atPath: exe.path) else {
            throw MKSSError.gameNotInstalled(profile.title, folder)
        }

        let effectiveDXMT = variant?.dxmtSettings ?? profile.dxmtSettings
        let effectiveIni = variant?.iniEdits ?? profile.iniEdits

        for item in effectiveDXMT where Self.tunedOnlyDXMTKeys.contains(item.key) {
            guard bottle.config.engine == .tuned else {
                throw MKSSError.tunedOnlyDXMTKey(item.key)
            }
        }
        for edit in effectiveIni where Self.isStructValue(edit.value) {
            throw MKSSError.structValueUnsupported(key: edit.key)
        }

        var done: [String] = []

        if !profile.patches.isEmpty {
            let applied = try BytePatch.apply(profile.patches, to: exe, fileManager: fileManager)
            if applied > 0 {
                done.append("Fixed \(applied) spots in \(profile.executable) (original kept as \(profile.executable).bridge-original)")
            }
        }

        if !effectiveDXMT.isEmpty {
            if variant != nil {
                // Variant profiles use bottle-scoped DXMT_CONFIG_FILE with an explicit
                // executable section so cwd differences never silently bypass settings.
                try fileManager.createDirectory(at: configsDirectory, withIntermediateDirectories: true)
                let conf = managedDXMTConfigURL(for: profile)
                let text = Self.dxmtConf(effectiveDXMT, section: profile.processExecutableName)
                if (try? String(contentsOf: conf, encoding: .utf8)) != text {
                    try text.write(to: conf, atomically: true, encoding: .utf8)
                    done.append("Wrote \(conf.lastPathComponent): " + effectiveDXMT.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))
                }
            } else {
                let conf = folder.appendingPathComponent("dxmt.conf")
                let text = Self.dxmtConf(effectiveDXMT)
                if (try? String(contentsOf: conf, encoding: .utf8)) != text {
                    try text.write(to: conf, atomically: true, encoding: .utf8)
                    done.append("Wrote dxmt.conf: " + effectiveDXMT.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))
                }
            }
        }

        done += try writeFirstSettings(for: profile)
        let grouped = Dictionary(grouping: effectiveIni) { "\($0.root)/\($0.file)" }
        for (_, edits) in grouped.sorted(by: { $0.key < $1.key }) {
            let first = edits[0]
            guard let dir = settingsDirectory(for: first.root, profile: profile) else {
                throw MKSSError.settingsNotFound(profile.title)
            }
            let url = dir.appendingPathComponent(first.file)
            // A file with only our line in it would replace the game's own defaults.
            if variant == nil, !fileManager.fileExists(atPath: url.path) { continue }
            let before = try IniFile.read(url, fileManager: fileManager)
            var after = before
            for edit in edits {
                after = IniFile.setting(edit.key, to: edit.value, in: edit.section, of: after)
            }
            guard after != before else { continue }
            let backup = url.appendingPathExtension("bridge-backup")
            if !fileManager.fileExists(atPath: backup.path), fileManager.fileExists(atPath: url.path) {
                try fileManager.copyItem(at: url, to: backup)
            }
            try IniFile.write(after, to: url)
            done.append("Updated \(first.file): " + edits.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))
        }
        return done
    }

    /// Writes `everyStartEdits`. The game drops lines it does not know when it
    /// rewrites a file, and a picture preset may replace it.
    @discardableResult
    public func applyEveryStart(_ profile: GameProfile) throws -> [String] {
        var done: [String] = []
        for (_, edits) in Dictionary(grouping: profile.everyStartEdits, by: { "\($0.root)/\($0.file)" }) {
            // No folder yet: the game has not run, and makes it on the first start.
            guard let dir = settingsDirectory(for: edits[0].root, profile: profile) else { continue }
            let url = dir.appendingPathComponent(edits[0].file)
            let before = try IniFile.read(url, fileManager: fileManager)
            let after = edits.reduce(before) { IniFile.setting($1.key, to: $1.value, in: $1.section, of: $0) }
            guard after != before else { continue }
            try IniFile.write(after, to: url)
            done.append("Updated \(edits[0].file): " + edits.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))
        }
        return done
    }

    /// Takes out what `applyEveryStart` wrote. A value the player changed stays.
    private func removeEveryStart(_ profile: GameProfile) throws -> [String] {
        var done: [String] = []
        for (_, edits) in Dictionary(grouping: profile.everyStartEdits, by: { "\($0.root)/\($0.file)" }) {
            guard let dir = settingsDirectory(for: edits[0].root, profile: profile) else { continue }
            let url = dir.appendingPathComponent(edits[0].file)
            guard fileManager.fileExists(atPath: url.path) else { continue }
            let before = try IniFile.read(url, fileManager: fileManager)
            let after = edits.reduce(before) { text, edit in
                IniFile.value(of: edit.key, in: edit.section, of: text) == edit.value
                    ? IniFile.removing(edit.key, in: edit.section, of: text, dropEmptySection: true) : text
            }
            guard after != before else { continue }
            try IniFile.write(after, to: url)
            done.append("Removed Bridge's memory settings from \(edits[0].file)")
        }
        return done
    }

    /// Writes the first settings of a game that has never been started. A
    /// game with settings already, the player's own, is left alone.
    private func writeFirstSettings(for profile: GameProfile) throws -> [String] {
        guard let first = profile.firstStartEdits.first, case .myGames(let folder) = first.root,
              let dir = myGamesFolder(folder) ?? userDirectories().first?
                .appendingPathComponent("Documents/My Games/\(folder)", isDirectory: true)
        else { return [] }
        let target = dir.appendingPathComponent(first.file)
        guard !fileManager.fileExists(atPath: target.path) else { return [] }
        let screen = CGDisplayBounds(CGMainDisplayID())
        var text = ""
        for edit in profile.firstStartEdits {
            let value = edit.value
                .replacingOccurrences(of: "{width}", with: "\(Int(screen.width))")
                .replacingOccurrences(of: "{height}", with: "\(Int(screen.height))")
            text = IniFile.setting(edit.key, to: value, in: edit.section, of: text)
        }
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        try IniFile.write(text.replacingOccurrences(of: "\n", with: "\r\n"), to: target)
        for (file, template) in profile.iniTemplates {
            let source = gameFolder(profile).appendingPathComponent(template)
            let copy = dir.appendingPathComponent(file)
            guard fileManager.fileExists(atPath: source.path), !fileManager.fileExists(atPath: copy.path) else { continue }
            try fileManager.copyItem(at: source, to: copy)
        }
        return ["Wrote first settings for this screen to \(first.file)"]
    }

    /// The variant whose settings are all in the game's files right now.
    public func activeVariant(of profile: GameProfile) -> GameVariant? {
        profile.variants.first { variant in
            !variant.iniEdits.isEmpty && Dictionary(grouping: variant.iniEdits, by: \.file).values.allSatisfy { edits in
                guard let dir = settingsDirectory(for: edits[0].root, profile: profile),
                      let text = try? IniFile.read(dir.appendingPathComponent(edits[0].file), fileManager: fileManager)
                else { return false }
                return edits.allSatisfy { edit in
                    guard let now = IniFile.value(of: edit.key, in: edit.section, of: text)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
                    if let a = Double(now), let b = Double(edit.value) { return a == b }
                    return now == edit.value
                }
            }
        }
    }

    /// Whether the game has made the file its picture settings live in.
    public func hasPictureSettings(_ profile: GameProfile) -> Bool {
        guard let edit = profile.variants.first?.iniEdits.first,
              let dir = settingsDirectory(for: edit.root, profile: profile) else { return false }
        return fileManager.fileExists(atPath: dir.appendingPathComponent(edit.file).path)
    }

    /// Puts back every setting Bridge manages for `profile`, in any variant, to
    /// what it was before Bridge first changed it. Everything else in the files,
    /// such as options the player has changed in the game since, is left alone.
    @discardableResult
    func revertManagedSettings(_ profile: GameProfile) throws -> [String] {
        if isGameRunning(profile) {
            throw MKSSError.gameRunning(profile.processExecutableName)
        }
        var reverted: [String] = []
        let allEdits = profile.iniEdits + profile.variants.flatMap(\.iniEdits)
        for (_, edits) in Dictionary(grouping: allEdits, by: { "\($0.root)|\($0.file)" }).sorted(by: { $0.key < $1.key }) {
            guard let dir = settingsDirectory(for: edits[0].root, profile: profile) else { continue }
            let url = dir.appendingPathComponent(edits[0].file)
            let backup = url.appendingPathExtension("bridge-backup")
            // No backup means Bridge has not changed this file.
            guard fileManager.fileExists(atPath: backup.path), fileManager.fileExists(atPath: url.path) else { continue }
            let original = try IniFile.read(backup, fileManager: fileManager)
            let before = try IniFile.read(url, fileManager: fileManager)
            var after = before
            for edit in edits {
                if let value = IniFile.value(of: edit.key, in: edit.section, of: original) {
                    after = IniFile.setting(edit.key, to: value, in: edit.section, of: after)
                } else {
                    after = IniFile.removing(
                        edit.key, in: edit.section, of: after,
                        dropEmptySection: !IniFile.hasSection(edit.section, in: original))
                }
            }
            if after != before {
                try IniFile.write(after, to: url)
                reverted.append("Put back Bridge's changes in \(edits[0].file)")
            }
        }
        return reverted
    }

    /// Undoes everything Bridge changed for `profile`: the executable fix, its
    /// settings and its DXMT configs. The player's own settings are kept.
    @discardableResult
    public func restore(_ profile: GameProfile) throws -> [String] {
        if isGameRunning(profile) {
            throw MKSSError.gameRunning(profile.processExecutableName)
        }
        var restored: [String] = []
        let folder = gameFolder(profile)
        let exe = folder.appendingPathComponent(profile.executable)
        let exeBackup = exe.appendingPathExtension("bridge-original")
        // After a game update the backup is an older version of the game, so it
        // only goes back over a file that still carries our fix.
        if fileManager.fileExists(atPath: exeBackup.path), patchState(profile) == .patched {
            if fileManager.fileExists(atPath: exe.path) { try fileManager.removeItem(at: exe) }
            try fileManager.moveItem(at: exeBackup, to: exe)
            restored.append("Restored \(profile.executable) from backup")
        }

        let legacyConf = folder.appendingPathComponent("dxmt.conf")
        if fileManager.fileExists(atPath: legacyConf.path),
           (try? String(contentsOf: legacyConf, encoding: .utf8))?.hasPrefix("# Written by Bridge MKSS.") == true {
            try fileManager.removeItem(at: legacyConf)
            restored.append("Removed dxmt.conf")
        }
        let managedConf = managedDXMTConfigURL(for: profile)
        if fileManager.fileExists(atPath: managedConf.path) {
            try fileManager.removeItem(at: managedConf)
            restored.append("Removed \(managedConf.lastPathComponent)")
        }

        restored += try revertManagedSettings(profile)
        restored += try removeEveryStart(profile)
        // The next change starts from today's settings, not from the old backup.
        for edit in profile.iniEdits + profile.variants.flatMap(\.iniEdits) {
            guard let dir = settingsDirectory(for: edit.root, profile: profile) else { continue }
            let backup = dir.appendingPathComponent(edit.file).appendingPathExtension("bridge-backup")
            if fileManager.fileExists(atPath: backup.path) { try fileManager.removeItem(at: backup) }
        }
        return restored
    }

    /// Whether the game files still carry the profile's fixes.
    public func patchState(_ profile: GameProfile) -> BytePatch.State? {
        guard !profile.patches.isEmpty,
              let data = try? Data(contentsOf: gameFolder(profile).appendingPathComponent(profile.executable))
        else { return nil }
        let states = Set(profile.patches.map { $0.state(in: data) })
        return states.count == 1 ? states.first : .unknown
    }
}

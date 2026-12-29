import Foundation

/// A Steam game discovered inside a bottle (installed or available via recipe).
public struct SteamGame: Identifiable, Equatable, Hashable {
    public let appID: Int
    public let name: String
    public let installDirName: String?
    public let sizeOnDiskBytes: Int64
    public let lastPlayed: Date?
    public let isInstalled: Bool
    public let profileID: String?
    public let recipe: GameRecipe?
    public let antiCheat: AntiCheatEntry?
    public let headerImageURL: URL?
    public let capsuleImageURL: URL?
    public let heroImageURL: URL?
    public let logoImageURL: URL?

    public var id: Int { appID }

    public var isBlockedByAntiCheat: Bool {
        antiCheat?.blocksMacOS == true
    }

    public var formattedSize: String? {
        guard isInstalled, sizeOnDiskBytes > 0 else { return nil }
        let gb = Double(sizeOnDiskBytes) / 1_000_000_000.0
        if gb >= 1.0 {
            return String(format: "%.1f GB", gb)
        }
        let mb = Double(sizeOnDiskBytes) / 1_000_000.0
        return String(format: "%.0f MB", mb)
    }
}

/// Scans a bottle's Steam installation (`steamapps/appmanifest_*.acf` and
/// `appcache/librarycache/`) and enriches every game with community JSON recipes
/// and anti-cheat guardrails.
public struct SteamLibrary {
    public let bottle: Bottle
    public let recipeStore: GameRecipeStore
    private let fileManager: FileManager

    /// Known Steam runtime/redistributable AppIDs that are not playable games.
    public static let ignoredAppIDs: Set<Int> = [
        228980,   // Steamworks Common Redistributables
        1070560,  // Steam Linux Runtime
        1391110,  // Steam Linux Runtime - Soldier
        1628350,  // Steam Linux Runtime - Sniper
        1493710,  // Proton Experimental
    ]

    public init(
        bottle: Bottle,
        recipeStore: GameRecipeStore = .shared,
        fileManager: FileManager = .default
    ) {
        self.bottle = bottle
        self.recipeStore = recipeStore
        self.fileManager = fileManager
    }

    public var steamRoot: URL {
        bottle.driveC.appendingPathComponent("Program Files (x86)/Steam")
    }

    public var steamAppsURL: URL {
        steamRoot.appendingPathComponent("steamapps")
    }

    public var libraryCacheURL: URL {
        steamRoot.appendingPathComponent("appcache/librarycache")
    }

    /// All Steam `steamapps` folders configured in this bottle, including
    /// external libraries listed in `steamapps/libraryfolders.vdf`.
    public func allSteamAppsDirectories() -> [URL] {
        var dirs: [URL] = [steamAppsURL]
        var seen: Set<String> = [steamAppsURL.standardizedFileURL.path]

        let vdfURL = steamAppsURL.appendingPathComponent("libraryfolders.vdf")
        if let text = try? String(contentsOf: vdfURL, encoding: .utf8) {
            for winPath in Self.parseLibraryPaths(text) {
                if let resolved = resolveWindowsPath(winPath) {
                    let appsDir = resolved.appendingPathComponent("steamapps", isDirectory: true)
                    let key = appsDir.standardizedFileURL.path
                    if fileManager.fileExists(atPath: appsDir.path), seen.insert(key).inserted {
                        dirs.append(appsDir)
                    }
                }
            }
        }
        return dirs
    }

    private func resolveWindowsPath(_ winPath: String) -> URL? {
        let normalized = winPath.replacingOccurrences(of: "\\\\", with: "\\")
        guard normalized.count >= 2, normalized[normalized.index(after: normalized.startIndex)] == ":" else {
            return nil
        }
        let driveLetter = String(normalized.prefix(1)).lowercased()
        let rest = String(normalized.dropFirst(2))
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let driveURL = bottle.url.appendingPathComponent("dosdevices/\(driveLetter):", isDirectory: true)
        if driveLetter == "z" {
            return URL(fileURLWithPath: "/" + rest)
        }
        guard fileManager.fileExists(atPath: driveURL.path) else {
            if driveLetter == "c" {
                return bottle.driveC.appendingPathComponent(rest)
            }
            return nil
        }
        return driveURL.resolvingSymlinksInPath().appendingPathComponent(rest)
    }

    static func parseLibraryPaths(_ vdf: String) -> [String] {
        var paths: [String] = []
        for rawLine in vdf.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("\"") else { continue }
            let tokens = parseVDFQuotedPair(trimmed)
            if tokens.count == 2 && tokens[0].lowercased() == "path" && !tokens[1].isEmpty {
                paths.append(tokens[1])
            }
        }
        return paths
    }

    /// Resolves `steamapps/common/<installdir>` for an installed Steam AppID across all configured Steam libraries.
    public func installDirectory(forAppID appID: Int) -> URL? {
        for appsDir in allSteamAppsDirectories() {
            let manifestURL = appsDir.appendingPathComponent("appmanifest_\(appID).acf")
            guard let text = try? String(contentsOf: manifestURL, encoding: .utf8),
                  let manifest = Self.parseManifest(text),
                  let dirName = manifest.installDir, !dirName.isEmpty
            else { continue }
            let dir = appsDir.appendingPathComponent("common/\(dirName)", isDirectory: true)
            if fileManager.fileExists(atPath: dir.path) { return dir }
        }
        return nil
    }

    /// Runs `AutoOptimizer` static inspection on an installed Steam game's folder.
    public func autoAnalysis(forAppID appID: Int) -> AutoOptimizer.Analysis? {
        guard let dir = installDirectory(forAppID: appID) else { return nil }
        return AutoOptimizer.analyze(path: dir, fileManager: fileManager)
    }

    /// Discovers installed Steam games across all configured Steam libraries, sorted by most recently played.
    public func installedGames() -> [SteamGame] {
        var gamesByID: [Int: SteamGame] = [:]
        for appsDir in allSteamAppsDirectories() {
            guard let entries = try? fileManager.contentsOfDirectory(
                at: appsDir, includingPropertiesForKeys: nil)
            else { continue }

            for url in entries where url.lastPathComponent.hasPrefix("appmanifest_") && url.pathExtension == "acf" {
                guard let text = try? String(contentsOf: url, encoding: .utf8),
                      let manifest = Self.parseManifest(text),
                      manifest.isFullyInstalled,
                      !Self.ignoredAppIDs.contains(manifest.appID),
                      gamesByID[manifest.appID] == nil
                else { continue }

                let profile = GameProfile.all.first { $0.steamAppID == manifest.appID }
                let recipe = recipeStore.recipe(forAppID: manifest.appID)
                var antiCheat = recipeStore.antiCheat(forAppID: manifest.appID)
                if antiCheat == nil, recipe == nil,
                   let dirName = manifest.installDir, !dirName.isEmpty
                {
                    let installDir = appsDir.appendingPathComponent("common/\(dirName)", isDirectory: true)
                    if let detected = AutoOptimizer.analyze(path: installDir, fileManager: fileManager).antiCheat {
                        antiCheat = detected.asAntiCheatEntry(appID: manifest.appID, gameName: manifest.name)
                    }
                }
                let art = artwork(for: manifest.appID)
                gamesByID[manifest.appID] = SteamGame(
                    appID: manifest.appID,
                    name: manifest.name,
                    installDirName: manifest.installDir,
                    sizeOnDiskBytes: manifest.sizeOnDisk,
                    lastPlayed: manifest.lastPlayed > 0 ? Date(timeIntervalSince1970: TimeInterval(manifest.lastPlayed)) : nil,
                    isInstalled: true,
                    profileID: profile?.id ?? recipe?.id,
                    recipe: recipe,
                    antiCheat: antiCheat,
                    headerImageURL: art.header,
                    capsuleImageURL: art.capsule,
                    heroImageURL: art.hero,
                    logoImageURL: art.logo
                )
            }
        }

        return gamesByID.values.sorted { lhs, rhs in
            let lTime = lhs.lastPlayed?.timeIntervalSince1970 ?? 0
            let rTime = rhs.lastPlayed?.timeIntervalSince1970 ?? 0
            if lTime != rTime { return lTime > rTime }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// Returns curated recipe-backed games not yet installed in this bottle,
    /// so players can browse compatible titles and open Steam to install them.
    public func uninstalledSuggestedGames(excluding installed: [SteamGame]) -> [SteamGame] {
        let installedIDs = Set(installed.map(\.appID))
        let recipes = recipeStore.allRecipes()
        if !recipes.isEmpty {
            return recipes.compactMap { recipe in
                guard !installedIDs.contains(recipe.steamAppID) else { return nil }
                let art = artwork(for: recipe.steamAppID)
                let antiCheat = recipeStore.antiCheat(forAppID: recipe.steamAppID)
                return SteamGame(
                    appID: recipe.steamAppID,
                    name: recipe.name,
                    installDirName: nil,
                    sizeOnDiskBytes: 0,
                    lastPlayed: nil,
                    isInstalled: false,
                    profileID: recipe.id,
                    recipe: recipe,
                    antiCheat: antiCheat,
                    headerImageURL: art.header,
                    capsuleImageURL: art.capsule,
                    heroImageURL: art.hero,
                    logoImageURL: art.logo
                )
            }
        }
        return GameProfile.all.compactMap { profile in
            guard !installedIDs.contains(profile.steamAppID) else { return nil }
            let art = artwork(for: profile.steamAppID)
            return SteamGame(
                appID: profile.steamAppID,
                name: profile.title,
                installDirName: nil,
                sizeOnDiskBytes: 0,
                lastPlayed: nil,
                isInstalled: false,
                profileID: profile.id,
                recipe: nil,
                antiCheat: nil,
                headerImageURL: art.header,
                capsuleImageURL: art.capsule,
                heroImageURL: art.hero,
                    logoImageURL: art.logo
            )
        }
    }

    struct Manifest: Equatable {
        let appID: Int
        let name: String
        let installDir: String?
        let sizeOnDisk: Int64
        let lastPlayed: Int64
        let stateFlags: Int?

        /// Steam's `StateFlags` bit 4 (`0x4`) means fully installed; when omitted
        /// (e.g., minimal test manifests), treat as installed.
        var isFullyInstalled: Bool {
            guard let stateFlags else { return true }
            return (stateFlags & 4) != 0
        }
    }

    /// Parses key fields from a Steam `appmanifest_<id>.acf` VDF file.
    static func parseManifest(_ content: String) -> Manifest? {
        var fields: [String: String] = [:]
        for rawLine in content.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("\"") else { continue }
            let tokens = parseVDFQuotedPair(trimmed)
            guard tokens.count == 2 else { continue }
            let key = tokens[0].lowercased()
            if fields[key] == nil {
                fields[key] = tokens[1]
            }
        }
        guard let appIDStr = fields["appid"], let appID = Int(appIDStr),
              let name = fields["name"], !name.isEmpty
        else { return nil }
        let size = Int64(fields["sizeondisk"] ?? "0") ?? 0
        let lastPlayed = Int64(fields["lastplayed"] ?? "0") ?? 0
        let stateFlags = fields["stateflags"].flatMap(Int.init)
        return Manifest(
            appID: appID,
            name: name,
            installDir: fields["installdir"],
            sizeOnDisk: size,
            lastPlayed: lastPlayed,
            stateFlags: stateFlags
        )
    }

    private static func parseVDFQuotedPair(_ line: String) -> [String] {
        var result: [String] = []
        var inQuote = false
        var current = ""
        var escaped = false
        for ch in line {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && inQuote {
                escaped = true
                continue
            }
            if ch == "\"" {
                if inQuote {
                    result.append(current)
                    current = ""
                    inQuote = false
                } else {
                    inQuote = true
                }
                continue
            }
            if inQuote {
                current.append(ch)
            }
        }
        return result
    }

    /// Locates local Steam header, capsule, hero, and logo images inside `appcache/librarycache/`.
    public func artwork(for appID: Int) -> (header: URL?, capsule: URL?, hero: URL?, logo: URL?) {
        var header: URL?
        var capsule: URL?
        var hero: URL?
        var logo: URL?

        let appDir = libraryCacheURL.appendingPathComponent("\(appID)")
        if let enumerator = fileManager.enumerator(
            at: appDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                let name = fileURL.lastPathComponent.lowercased()
                if name == "library_header.jpg" || name == "header.jpg" {
                    header = header ?? fileURL
                } else if name == "library_capsule.jpg" || name == "library_600x900.jpg" {
                    capsule = capsule ?? fileURL
                } else if name == "library_hero.jpg" {
                    hero = hero ?? fileURL
                } else if name == "logo.png" || name == "library_logo.png" {
                    logo = logo ?? fileURL
                }
            }
        }

        let legacyHeader = libraryCacheURL.appendingPathComponent("\(appID)_header.jpg")
        if header == nil, fileManager.fileExists(atPath: legacyHeader.path) { header = legacyHeader }
        let legacyCapsule = libraryCacheURL.appendingPathComponent("\(appID)_library_600x900.jpg")
        if capsule == nil, fileManager.fileExists(atPath: legacyCapsule.path) { capsule = legacyCapsule }
        let legacyHero = libraryCacheURL.appendingPathComponent("\(appID)_library_hero.jpg")
        if hero == nil, fileManager.fileExists(atPath: legacyHero.path) { hero = legacyHero }

        let legacyLogo = libraryCacheURL.appendingPathComponent("\(appID)_logo.png")
        if logo == nil, fileManager.fileExists(atPath: legacyLogo.path) { logo = legacyLogo }

        return (header, capsule, hero, logo)
    }

    /// Whether the game's settings folder already exists on disk (i.e. game was launched at least once).
    public func hasSettingsFiles(for recipe: GameRecipe) -> Bool {
        if let vs = recipe.vsyncSetting {
            let path = RecipePath(rootType: vs.rootType, subpath: vs.subpath)
            if let dir = recipeStore.resolveDirectory(for: path, in: bottle, appID: recipe.steamAppID) {
                return fileManager.fileExists(atPath: dir.appendingPathComponent(vs.file).path)
            }
            return false
        }
        if let firstEdit = recipe.presets.compactMap({ $0.iniEdits?.first }).first {
            let path = RecipePath(rootType: firstEdit.rootType, subpath: firstEdit.subpath)
            if let dir = recipeStore.resolveDirectory(for: path, in: bottle, appID: recipe.steamAppID) {
                return fileManager.fileExists(atPath: dir.appendingPathComponent(firstEdit.file).path)
            }
            return false
        }
        if recipe.presets.contains(where: { $0.mkssVariant != nil }),
           let profile = GameProfile.all.first(where: { $0.steamAppID == recipe.steamAppID }) {
            return MKSS(bottle: bottle).hasPictureSettings(profile)
        }
        if let savePath = recipe.savePath {
            return recipeStore.resolveDirectory(for: savePath, in: bottle, appID: recipe.steamAppID) != nil
        }
        return true
    }

    /// Stored in place of a preset ID once the player has changed single options.
    public static let ownSettings = "own"

    /// Infers the active preset ID for a game recipe from bottle config or local files.
    public func activePresetID(for recipe: GameRecipe) -> String? {
        guard hasSettingsFiles(for: recipe) else { return nil }
        if bottle.config.selectedPresets[recipe.id] == Self.ownSettings { return nil }
        // These settings can also be changed in the game's launcher, so the files decide.
        if let profile = GameProfile.all.first(where: { $0.steamAppID == recipe.steamAppID }),
           !profile.iniEdits.isEmpty, !profile.variants.isEmpty {
            let active = MKSS(bottle: bottle).activeVariant(of: profile)
            return recipe.presets.first { $0.mkssVariant != nil && $0.mkssVariant == active?.id }?.id
        }
        if let saved = bottle.config.selectedPresets[recipe.id],
           recipe.presets.contains(where: { $0.id == saved })
        {
            return saved
        }
        // Fallback detection for Palworld if user ran CLI MKSS before opening Bridge.app.
        if recipe.id == "palworld",
           let dir = recipeStore.resolveDirectory(for: RecipePath(rootType: "localAppData", subpath: "Pal/Saved/Config/Windows"), in: bottle, appID: recipe.steamAppID)
        {
            let engineText = (try? Data(contentsOf: dir.appendingPathComponent("Engine.ini")))
                .flatMap { String(data: $0, encoding: .isoLatin1) } ?? ""
            let gusText = (try? Data(contentsOf: dir.appendingPathComponent("GameUserSettings.ini")))
                .flatMap { String(data: $0, encoding: .isoLatin1) } ?? ""
            if engineText.contains("r.ShadowQuality=0") || engineText.contains("r.SkeletalMeshLODBias=1") {
                return "max-smooth"
            }
            if gusText.contains("sg.ShadowQuality=1") || engineText.contains("r.AmbientOcclusionLevels=1") {
                return "sharp"
            }
            return "balanced"
        }
        return recipe.presets.first?.id
    }
}

import Foundation

public enum CompatibilityStatus: String, Codable, CaseIterable {
    case verified
    case playable
    case experimental
    case unsupported
}

public struct RecipePath: Codable, Equatable, Hashable {
    /// One of: "localAppData", "myGames", "gameFolder"
    public let rootType: String
    public let subpath: String

    public init(rootType: String, subpath: String) {
        self.rootType = rootType
        self.subpath = subpath
    }

    public func toSettingsRoot() -> SettingsRoot? {
        switch rootType {
        case "localAppData": return .localAppData(subpath)
        case "myGames": return .myGames(subpath)
        case "gameFolder": return .gameFolder(subpath)
        default: return nil
        }
    }
}

public struct RecipeVSyncSetting: Codable, Equatable, Hashable {
    public let rootType: String
    public let subpath: String
    public let file: String
    public let section: String
    public let key: String
    public let trueValue: String
    public let falseValue: String
    public let frameLimitKey: String?
    public let uncappedValue: String?
    public let cappedValue: String?

    public func toSettingsRoot() -> SettingsRoot? {
        RecipePath(rootType: rootType, subpath: subpath).toSettingsRoot()
    }
}

public struct RecipeIniEdit: Codable, Equatable, Hashable {
    public let rootType: String
    public let subpath: String
    public let file: String
    public let section: String
    public let key: String
    public let value: String

    public func toIniEdit() -> IniEdit? {
        guard let root = RecipePath(rootType: rootType, subpath: subpath).toSettingsRoot() else { return nil }
        return IniEdit(root: root, file: file, section: section, key: key, value: value)
    }
}

public struct RecipePreset: Codable, Equatable, Identifiable, Hashable {
    public let id: String
    public let labelEn: String
    public let labelTh: String
    /// Optional built-in MKSS variant ID (e.g. `dx12-max-smooth`) when paired with `GameProfile`.
    public let mkssVariant: String?
    public let environment: [String: String]?
    public let iniEdits: [RecipeIniEdit]?

    public func localizedLabel(thai: Bool) -> String {
        thai ? labelTh : labelEn
    }
}

/// Community-extensible JSON recipe describing how a Windows Steam game runs
/// cleanly on Apple Silicon via Bridge.
public struct GameRecipe: Codable, Equatable, Identifiable, Hashable {
    public let id: String
    public let steamAppID: Int
    public let name: String
    public let status: CompatibilityStatus
    public let recommendedBackend: GraphicsBackend
    public let metalFX: Bool
    public let launchArguments: [String]
    public let requiredRuntimes: [String]
    public let savePath: RecipePath?
    public let vsyncSetting: RecipeVSyncSetting?
    public let presets: [RecipePreset]
    public let notes: String?
    public let notesTh: String?

    public func localizedNotes(thai: Bool) -> String? {
        thai ? notesTh ?? notes : notes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        steamAppID = try c.decode(Int.self, forKey: .steamAppID)
        name = try c.decode(String.self, forKey: .name)
        status = try c.decode(CompatibilityStatus.self, forKey: .status)
        recommendedBackend = try c.decode(GraphicsBackend.self, forKey: .recommendedBackend)
        metalFX = try c.decodeIfPresent(Bool.self, forKey: .metalFX) ?? false
        launchArguments = try c.decodeIfPresent([String].self, forKey: .launchArguments) ?? []
        requiredRuntimes = try c.decodeIfPresent([String].self, forKey: .requiredRuntimes) ?? []
        savePath = try c.decodeIfPresent(RecipePath.self, forKey: .savePath)
        vsyncSetting = try c.decodeIfPresent(RecipeVSyncSetting.self, forKey: .vsyncSetting)
        presets = try c.decodeIfPresent([RecipePreset].self, forKey: .presets) ?? []
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        notesTh = try c.decodeIfPresent(String.self, forKey: .notesTh)
    }
}

/// Known anti-cheat record used to warn players before downloading games whose
/// kernel-level anti-cheat blocks Wine/macOS.
public struct AntiCheatEntry: Codable, Equatable, Identifiable, Hashable {
    public let steamAppID: Int
    public let name: String
    public let antiCheat: String
    public let blocksMacOS: Bool
    public let note: String

    public var id: Int { steamAppID }
}

/// Loads bundled JSON recipes (`Resources/recipes/*.json`) merged with optional
/// user-local overrides in `~/Library/Application Support/Bridge/Recipes/`.
public struct GameRecipeStore {
    public let bundledResourcesURL: URL?
    public let userRecipesURL: URL
    private let fileManager: FileManager

    public init(
        bundledResourcesURL: URL? = GameRecipeStore.locateBundledResources(),
        userRecipesURL: URL = GameRecipeStore.defaultUserRecipesURL(),
        fileManager: FileManager = .default
    ) {
        self.bundledResourcesURL = bundledResourcesURL
        self.userRecipesURL = userRecipesURL
        self.fileManager = fileManager
    }

    public static let shared = GameRecipeStore()

    public static func defaultUserRecipesURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Bridge/Recipes", isDirectory: true)
    }

    private final class BundleAnchor {}

    /// Finds the bundled `Resources` directory safely across `swift test`,
    /// standalone `bridge` CLI, and a packaged `Bridge.app` without invoking
    /// SwiftPM's fatalError-prone `Bundle.module` accessor on relocated apps.
    public static func locateBundledResources() -> URL? {
        let fm = FileManager.default
        let bundleName = "Bridge_BridgeCore.bundle"

        var bundleURLs: [URL] = []
        // 1. Inside Bridge.app/Contents/Resources/Bridge_BridgeCore.bundle
        if let appRes = Bundle.main.resourceURL {
            bundleURLs.append(appRes.appendingPathComponent(bundleName))
            bundleURLs.append(appRes)
        }
        // 2. Next to executable or CLI helper inside Bridge.app/Contents/MacOS/bridge -> ../Resources/
        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            bundleURLs.append(execDir.appendingPathComponent(bundleName))
            bundleURLs.append(execDir.deletingLastPathComponent().appendingPathComponent("Resources/\(bundleName)"))
        }
        // 3. Inside Bundle.main.bundleURL (SwiftPM CLI / test hosts)
        bundleURLs.append(Bundle.main.bundleURL.appendingPathComponent(bundleName))
        bundleURLs.append(Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(bundleName))
        // 4. Relative to the loaded BridgeCore / xctest bundle (covers `swift test`)
        let anchorBundle = Bundle(for: BundleAnchor.self)
        if let res = anchorBundle.resourceURL {
            bundleURLs.append(res.appendingPathComponent(bundleName))
            bundleURLs.append(res)
        }
        bundleURLs.append(anchorBundle.bundleURL.deletingLastPathComponent().appendingPathComponent(bundleName))
        bundleURLs.append(anchorBundle.bundleURL.appendingPathComponent(bundleName))
        // 5. Fallback for standalone CLI installed to /usr/local/bin or ~/.local/bin
        let home = fm.homeDirectoryForCurrentUser
        bundleURLs.append(home.appendingPathComponent("Applications/Bridge.app/Contents/Resources/\(bundleName)"))
        bundleURLs.append(URL(fileURLWithPath: "/Applications/Bridge.app/Contents/Resources/\(bundleName)"))
        bundleURLs.append(home.appendingPathComponent("Desktop/Bridge.app/Contents/Resources/\(bundleName)"))

        for candidate in bundleURLs {
            let roots: [URL]
            if let b = Bundle(url: candidate), let res = b.resourceURL {
                roots = [res.appendingPathComponent("Resources"), res]
            } else {
                roots = [
                    candidate.appendingPathComponent("Contents/Resources/Resources"),
                    candidate.appendingPathComponent("Contents/Resources"),
                    candidate.appendingPathComponent("Resources"),
                    candidate,
                ]
            }
            for root in roots where fm.fileExists(atPath: root.appendingPathComponent("recipes").path) {
                return root
            }
        }
        return nil
    }

    public func allRecipes() -> [GameRecipe] {
        var byAppID: [Int: GameRecipe] = [:]
        if let bundled = bundledResourcesURL?.appendingPathComponent("recipes") {
            for recipe in loadRecipes(in: bundled) {
                byAppID[recipe.steamAppID] = recipe
            }
        }
        // User-supplied recipes override bundled ones for the same AppID.
        for recipe in loadRecipes(in: userRecipesURL) {
            byAppID[recipe.steamAppID] = recipe
        }
        return byAppID.values.sorted { lhs, rhs in
            if lhs.status != rhs.status {
                let order: [CompatibilityStatus] = [.verified, .playable, .experimental, .unsupported]
                let li = order.firstIndex(of: lhs.status) ?? 99
                let ri = order.firstIndex(of: rhs.status) ?? 99
                if li != ri { return li < ri }
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public func recipe(forAppID appID: Int) -> GameRecipe? {
        allRecipes().first { $0.steamAppID == appID }
    }

    public func recipe(named query: String) -> GameRecipe? {
        let lower = query.lowercased()
        return allRecipes().first {
            $0.id.lowercased() == lower || $0.name.lowercased() == lower
        }
    }

    public func allAntiCheatEntries() -> [AntiCheatEntry] {
        guard let url = bundledResourcesURL?.appendingPathComponent("anticheat.json"),
              let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([AntiCheatEntry].self, from: data)
        else { return [] }
        return entries.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func antiCheat(forAppID appID: Int) -> AntiCheatEntry? {
        allAntiCheatEntries().first { $0.steamAppID == appID }
    }

    private func loadRecipes(in directory: URL) -> [GameRecipe] {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)
        else { return [] }
        let decoder = JSONDecoder()
        return urls
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? decoder.decode(GameRecipe.self, from: data)
            }
    }

    // MARK: - Generic Recipe-Driven Config Helpers (No Game-Specific Hardcoding)

    public func resolveDirectory(for path: RecipePath, in bottle: Bottle, appID: Int) -> URL? {
        guard let root = path.toSettingsRoot() else { return nil }
        let mkss = MKSS(bottle: bottle)
        switch root {
        case .localAppData(let subpath):
            return mkss.userDirectories().lazy
                .map { $0.appendingPathComponent("AppData/Local/\(subpath)", isDirectory: true) }
                .first { fileManager.fileExists(atPath: $0.path) }
        case .myGames(let subpath):
            return mkss.userDirectories().lazy
                .map { $0.appendingPathComponent("Documents/My Games/\(subpath)", isDirectory: true) }
                .first { fileManager.fileExists(atPath: $0.path) }
        case .gameFolder(let subpath):
            guard let installDir = SteamLibrary(bottle: bottle).installDirectory(forAppID: appID) else { return nil }
            let target = subpath.isEmpty ? installDir : installDir.appendingPathComponent(subpath, isDirectory: true)
            return fileManager.fileExists(atPath: target.path) ? target : nil
        }
    }

    public func readVSync(for recipe: GameRecipe, in bottle: Bottle) -> Bool? {
        guard let vs = recipe.vsyncSetting,
              let dir = resolveDirectory(for: RecipePath(rootType: vs.rootType, subpath: vs.subpath), in: bottle, appID: recipe.steamAppID)
        else { return nil }
        let url = dir.appendingPathComponent(vs.file)
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .isoLatin1)
        else { return nil }
        let prefix = "\(vs.key.lowercased())="
        let targetHeader = "[\(vs.section)]"
        var inTargetSection = false
        var fallbackMatch: Bool?

        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                inTargetSection = trimmed.caseInsensitiveCompare(targetHeader) == .orderedSame
                continue
            }
            if trimmed.lowercased().hasPrefix(prefix) {
                let value = String(trimmed.dropFirst(vs.key.count + 1))
                let matched = value.caseInsensitiveCompare(vs.trueValue) == .orderedSame
                if inTargetSection { return matched }
                if fallbackMatch == nil { fallbackMatch = matched }
            }
        }
        return fallbackMatch ?? false
    }

    public func writeVSync(_ enabled: Bool, for recipe: GameRecipe, in bottle: Bottle) throws {
        guard let vs = recipe.vsyncSetting else { return }
        if let profile = GameProfile.all.first(where: { $0.steamAppID == recipe.steamAppID }),
           MKSS(bottle: bottle).isGameRunning(profile)
        {
            throw MKSS.MKSSError.gameRunning(profile.processExecutableName)
        }
        guard let dir = resolveDirectory(for: RecipePath(rootType: vs.rootType, subpath: vs.subpath), in: bottle, appID: recipe.steamAppID) else {
            throw MKSS.MKSSError.settingsNotFound(recipe.name)
        }
        let url = dir.appendingPathComponent(vs.file)
        let before = try IniFile.read(url, fileManager: fileManager)
        var after = IniFile.setting(vs.key, to: enabled ? vs.trueValue : vs.falseValue, in: vs.section, of: before)
        if let limitKey = vs.frameLimitKey, let uncapped = vs.uncappedValue, let capped = vs.cappedValue {
            after = IniFile.setting(limitKey, to: enabled ? uncapped : capped, in: vs.section, of: after)
        }
        guard after != before else { return }
        try IniFile.write(after, to: url)
    }

    public func applyPreset(_ preset: RecipePreset, for recipe: GameRecipe, in bottle: Bottle) throws {
        if let profile = GameProfile.all.first(where: { $0.steamAppID == recipe.steamAppID }) {
            let mkss = MKSS(bottle: bottle)
            // Take back what the previous preset set, so nothing of it lingers.
            // Options the player changed in the game stay as they are.
            try mkss.revertManagedSettings(profile)
            if let variantID = preset.mkssVariant {
                _ = try mkss.apply(profile, variantID: variantID, allowExperimental: true)
                return
            } else if profile.isMeasured {
                _ = try mkss.apply(profile)
                return
            }
        }
        guard let edits = preset.iniEdits, !edits.isEmpty else { return }
        let grouped = Dictionary(grouping: edits) { "\($0.rootType)/\($0.subpath)/\($0.file)" }
        for (_, group) in grouped {
            let first = group[0]
            guard let dir = resolveDirectory(for: RecipePath(rootType: first.rootType, subpath: first.subpath), in: bottle, appID: recipe.steamAppID) else {
                throw MKSS.MKSSError.settingsNotFound(recipe.name)
            }
            let url = dir.appendingPathComponent(first.file)
            let before = try IniFile.read(url, fileManager: fileManager)
            var after = before
            for edit in group {
                after = IniFile.setting(edit.key, to: edit.value, in: edit.section, of: after)
            }
            if after != before {
                try IniFile.write(after, to: url)
            }
        }
    }
}

import Foundation

/// A Windows game from Epic Games Store discovered via `legendary`'s local data.
public struct EpicGame: Identifiable, Equatable, Hashable {
    public let appName: String
    public let title: String
    public let installPath: String?
    public let installSizeBytes: Int64
    public let executable: String?
    public let isInstalled: Bool

    public var id: String { appName }

    public var formattedSize: String? {
        guard isInstalled, installSizeBytes > 0 else { return nil }
        let gb = Double(installSizeBytes) / 1_000_000_000.0
        if gb >= 1.0 {
            return String(format: "%.1f GB", gb)
        }
        let mb = Double(installSizeBytes) / 1_000_000.0
        return String(format: "%.0f MB", mb)
    }
}

/// Reads `legendary`'s local `installed.json` and cached `metadata/*.json` directly
/// in Swift without spawning Python on every library refresh.
public struct EpicLibrary {
    public let epic: Epic
    private let fileManager: FileManager

    public init(epic: Epic = .default(), fileManager: FileManager = .default) {
        self.epic = epic
        self.fileManager = fileManager
    }

    public var installedJSONURL: URL {
        epic.configDirectory.appendingPathComponent("installed.json")
    }

    public var metadataDirectoryURL: URL {
        epic.configDirectory.appendingPathComponent("metadata", isDirectory: true)
    }

    public var isSignedIn: Bool {
        fileManager.fileExists(atPath: epic.configDirectory.appendingPathComponent("user.json").path)
    }

    /// Returns all Epic Windows games installed via Bridge's `legendary` config.
    public func installedGames() -> [EpicGame] {
        guard let data = try? Data(contentsOf: installedJSONURL),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]]
        else { return [] }

        return raw.compactMap { appName, entry in
            let title = (entry["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = (title?.isEmpty == false ? title! : appName)
            let installPath = entry["install_path"] as? String
            let size = (entry["install_size"] as? NSNumber)?.int64Value ?? 0
            let exe = entry["executable"] as? String
            return EpicGame(
                appName: appName,
                title: resolvedTitle,
                installPath: installPath,
                installSizeBytes: size,
                executable: exe,
                isInstalled: true
            )
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// Returns owned Windows Epic games cached in `metadata/*.json` that are not installed yet.
    public func uninstalledOwnedGames(excluding installed: [EpicGame]) -> [EpicGame] {
        let installedNames = Set(installed.map(\.appName))
        guard let files = try? fileManager.contentsOfDirectory(
            at: metadataDirectoryURL, includingPropertiesForKeys: nil)
        else { return [] }

        var games: [EpicGame] = []
        for url in files where url.pathExtension.lowercased() == "json" {
            guard let data = try? Data(contentsOf: url),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let appName = obj["app_name"] as? String,
                  !installedNames.contains(appName)
            else { continue }
            let title = (obj["app_title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let assetInfos = obj["asset_infos"] as? [String: Any]
            // Skip macOS-only or DLC entries without a Windows asset.
            if let assetInfos, assetInfos["Windows"] == nil { continue }
            games.append(EpicGame(
                appName: appName,
                title: (title?.isEmpty == false ? title! : appName),
                installPath: nil,
                installSizeBytes: 0,
                executable: nil,
                isInstalled: false
            ))
        }
        return games.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
}

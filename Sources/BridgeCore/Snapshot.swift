import Foundation

/// Saves and restores named snapshots of a bottle's tuning state
/// (`bottle.json`, `user.reg`, `bridge-configs/`, and game `.ini` configs)
/// so experimental graphics/engine tuning can always roll back in one command.
public struct BottleSnapshot {
    public let bottle: Bottle
    public let backupsRoot: URL
    let fileManager: FileManager

    public enum SnapshotError: Error, CustomStringConvertible {
        case invalidName(String)
        case notFound(name: String, bottle: String)

        public var description: String {
            switch self {
            case .invalidName(let name):
                return "Invalid snapshot name '\(name)'. Use letters, digits, '-', '_' or '.'."
            case .notFound(let name, let bottle):
                return "Snapshot '\(name)' not found for bottle '\(bottle)'."
            }
        }
    }

    public init(
        bottle: Bottle,
        backupsRoot: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.bottle = bottle
        if let backupsRoot {
            self.backupsRoot = backupsRoot
        } else {
            let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.backupsRoot = support.appendingPathComponent("Bridge/Backups/snapshots/\(bottle.name)", isDirectory: true)
        }
        self.fileManager = fileManager
    }

    public static func isValidName(_ name: String) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("."), name.count <= 64 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        return name.unicodeScalars.allSatisfy(allowed.contains)
    }

    public func url(for name: String) throws -> URL {
        guard Self.isValidName(name) else { throw SnapshotError.invalidName(name) }
        return backupsRoot.appendingPathComponent(name, isDirectory: true)
    }

    /// Saves `bottle.json`, `user.reg`, `bridge-configs/`, and known game config
    /// folders (e.g. Palworld `AppData/Local/Pal/Saved/Config/Windows`).
    @discardableResult
    public func save(named name: String) throws -> URL {
        let final = try url(for: name)
        // Built next to the old snapshot, which is replaced only once this one is complete.
        let dest = backupsRoot.appendingPathComponent(".saving-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: dest) }
        try fileManager.createDirectory(at: dest, withIntermediateDirectories: true)

        for file in ["bottle.json", "user.reg"] {
            let src = bottle.url.appendingPathComponent(file)
            if fileManager.fileExists(atPath: src.path) {
                try fileManager.copyItem(at: src, to: dest.appendingPathComponent(file))
            }
        }
        let configs = bottle.url.appendingPathComponent("bridge-configs", isDirectory: true)
        if fileManager.fileExists(atPath: configs.path) {
            try fileManager.copyItem(at: configs, to: dest.appendingPathComponent("bridge-configs", isDirectory: true))
        }

        // Snapshot Palworld Windows config folder if present.
        let mkss = MKSS(bottle: bottle, fileManager: fileManager)
        if let palCfg = mkss.settingsDirectory(for: .localAppData("Pal/Saved/Config/Windows"), profile: .palworld) {
            let palDest = dest.appendingPathComponent("palworld-config", isDirectory: true)
            try fileManager.copyItem(at: palCfg, to: palDest)
        }
        if fileManager.fileExists(atPath: final.path) { try fileManager.removeItem(at: final) }
        try fileManager.moveItem(at: dest, to: final)
        return final
    }

    /// Restores `bottle.json`, `user.reg`, `bridge-configs/`, and any saved
    /// game configs from snapshot `name`. Returns a summary of restored items.
    @discardableResult
    public func restore(named name: String) throws -> [String] {
        let src = try url(for: name)
        guard fileManager.fileExists(atPath: src.path) else {
            throw SnapshotError.notFound(name: name, bottle: bottle.name)
        }
        var restored: [String] = []
        for file in ["bottle.json", "user.reg"] {
            let from = src.appendingPathComponent(file)
            let to = bottle.url.appendingPathComponent(file)
            if fileManager.fileExists(atPath: from.path) {
                if fileManager.fileExists(atPath: to.path) { try fileManager.removeItem(at: to) }
                try fileManager.copyItem(at: from, to: to)
                restored.append(file)
            }
        }
        let cfgFrom = src.appendingPathComponent("bridge-configs", isDirectory: true)
        let cfgTo = bottle.url.appendingPathComponent("bridge-configs", isDirectory: true)
        if fileManager.fileExists(atPath: cfgFrom.path) {
            if fileManager.fileExists(atPath: cfgTo.path) { try fileManager.removeItem(at: cfgTo) }
            try fileManager.copyItem(at: cfgFrom, to: cfgTo)
            restored.append("bridge-configs/")
        }
        let palFrom = src.appendingPathComponent("palworld-config", isDirectory: true)
        if fileManager.fileExists(atPath: palFrom.path) {
            let mkss = MKSS(bottle: bottle, fileManager: fileManager)
            if let palTo = mkss.settingsDirectory(for: .localAppData("Pal/Saved/Config/Windows"), profile: .palworld) {
                for item in (try? fileManager.contentsOfDirectory(atPath: palFrom.path)) ?? [] where item.hasSuffix(".ini") {
                    let dstFile = palTo.appendingPathComponent(item)
                    if fileManager.fileExists(atPath: dstFile.path) { try fileManager.removeItem(at: dstFile) }
                    try fileManager.copyItem(at: palFrom.appendingPathComponent(item), to: dstFile)
                }
                restored.append("Palworld Config/*.ini")
            }
        }
        return restored
    }

    public func list() -> [String] {
        guard fileManager.fileExists(atPath: backupsRoot.path) else { return [] }
        return ((try? fileManager.contentsOfDirectory(atPath: backupsRoot.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted()
    }
}

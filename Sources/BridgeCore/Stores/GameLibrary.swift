import Foundation

public enum GameSource: String, Codable, CaseIterable, Hashable {
    case steam
    case epic
    case custom
}

/// Unified game entry spanning Steam, Epic Games, and Custom Windows `.exe` titles.
public struct LibraryGame: Identifiable, Equatable, Hashable {
    public enum Payload: Equatable, Hashable {
        case steam(SteamGame)
        case epic(EpicGame)
        case custom(CustomGame)
    }

    public let payload: Payload
    public let detectedAntiCheat: AntiCheatEntry?

    public init(_ steam: SteamGame) {
        self.payload = .steam(steam)
        self.detectedAntiCheat = steam.antiCheat
    }

    public init(_ epic: EpicGame, detectedAntiCheat: AntiCheatEntry? = nil) {
        self.payload = .epic(epic)
        if let detectedAntiCheat {
            self.detectedAntiCheat = detectedAntiCheat
        } else if let path = epic.installPath {
            let ac = AutoOptimizer.analyze(path: URL(fileURLWithPath: path)).antiCheat
            self.detectedAntiCheat = ac?.asAntiCheatEntry(appID: 0, gameName: epic.title)
        } else {
            self.detectedAntiCheat = nil
        }
    }

    public init(_ custom: CustomGame, detectedAntiCheat: AntiCheatEntry? = nil) {
        self.payload = .custom(custom)
        if let detectedAntiCheat {
            self.detectedAntiCheat = detectedAntiCheat
        } else {
            let ac = AutoOptimizer.analyze(path: custom.executableURL).antiCheat
            self.detectedAntiCheat = ac?.asAntiCheatEntry(appID: 0, gameName: custom.name)
        }
    }

    public var id: String {
        switch payload {
        case .steam(let g): return "steam:\(g.appID)"
        case .epic(let g): return "epic:\(g.appName)"
        case .custom(let g): return "custom:\(g.id)"
        }
    }

    public var source: GameSource {
        switch payload {
        case .steam: return .steam
        case .epic: return .epic
        case .custom: return .custom
        }
    }

    public var name: String {
        switch payload {
        case .steam(let g): return g.name
        case .epic(let g): return g.title
        case .custom(let g): return g.name
        }
    }

    public var isInstalled: Bool {
        switch payload {
        case .steam(let g): return g.isInstalled
        case .epic(let g): return g.isInstalled
        case .custom(let g): return FileManager.default.fileExists(atPath: g.executablePath)
        }
    }

    public var formattedSize: String? {
        switch payload {
        case .steam(let g): return g.formattedSize
        case .epic(let g): return g.formattedSize
        case .custom: return nil
        }
    }

    public var recipe: GameRecipe? {
        switch payload {
        case .steam(let g): return g.recipe
        case .epic, .custom: return nil
        }
    }

    public var antiCheat: AntiCheatEntry? {
        detectedAntiCheat
    }

    public var isBlockedByAntiCheat: Bool {
        antiCheat?.blocksMacOS == true
    }

    public var headerImageURL: URL? {
        if case .steam(let g) = payload { return g.headerImageURL }
        return nil
    }

    public var capsuleImageURL: URL? {
        if case .steam(let g) = payload { return g.capsuleImageURL }
        return nil
    }

    public var heroImageURL: URL? {
        if case .steam(let g) = payload { return g.heroImageURL }
        return nil
    }

    public var logoImageURL: URL? {
        if case .steam(let g) = payload { return g.logoImageURL }
        return nil
    }

    /// Where the game's files are, for looking up its engine.
    public func installLocation(in bottle: Bottle) -> URL? {
        switch payload {
        case .steam(let g): return SteamLibrary(bottle: bottle).installDirectory(forAppID: g.appID)
        case .epic(let g): return g.installPath.map { URL(fileURLWithPath: $0) }
        case .custom(let g): return g.executableURL
        }
    }

    public var steamGame: SteamGame? {
        if case .steam(let g) = payload { return g }
        return nil
    }

    public var epicGame: EpicGame? {
        if case .epic(let g) = payload { return g }
        return nil
    }

    public var customGame: CustomGame? {
        if case .custom(let g) = payload { return g }
        return nil
    }
}

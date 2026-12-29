import Foundation

/// A user-added standalone Windows executable (`.exe`) launched inside a Bridge bottle.
public struct CustomGame: Codable, Identifiable, Equatable, Hashable {
    public let id: String
    public var name: String
    public var executablePath: String
    public var arguments: [String]
    public var bottleName: String
    public var workingDirectory: String?
    public var addedAt: Date

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        executablePath: String,
        arguments: [String] = [],
        bottleName: String = "steam",
        workingDirectory: String? = nil,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.executablePath = executablePath
        self.arguments = arguments
        self.bottleName = bottleName
        self.workingDirectory = workingDirectory
        self.addedAt = addedAt
    }

    public var executableURL: URL {
        URL(fileURLWithPath: executablePath)
    }

    public var effectiveWorkingDirectory: URL {
        if let workingDirectory, !workingDirectory.isEmpty {
            return URL(fileURLWithPath: workingDirectory)
        }
        return executableURL.deletingLastPathComponent()
    }
}

/// Persists custom Windows `.exe` entries in `~/Library/Application Support/Bridge/custom-games.json`.
public struct CustomGameStore {
    public let fileURL: URL
    private let fileManager: FileManager

    public init(
        fileURL: URL = CustomGameStore.defaultFileURL(),
        fileManager: FileManager = .default
    ) {
        self.fileURL = fileURL
        self.fileManager = fileManager
    }

    public static func `default`() -> CustomGameStore {
        CustomGameStore()
    }

    public static func defaultFileURL() -> URL {
        if let override = ProcessInfo.processInfo.environment["BRIDGE_CUSTOM_GAMES"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Bridge/custom-games.json")
    }

    public func list() -> [CustomGame] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let items = (try? decoder.decode([CustomGame].self, from: data)) ?? []
        return items.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    @discardableResult
    public func add(
        executablePath: String,
        name: String? = nil,
        bottleName: String = "steam",
        arguments: [String] = []
    ) throws -> CustomGame {
        let standardized = URL(fileURLWithPath: executablePath).standardizedFileURL.path
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = (trimmedName?.isEmpty == false ? trimmedName! : nil)
            ?? URL(fileURLWithPath: standardized).deletingPathExtension().lastPathComponent

        var items = list()
        if let existing = items.first(where: { $0.executablePath == standardized && $0.bottleName == bottleName }) {
            return existing
        }
        let game = CustomGame(
            name: resolvedName,
            executablePath: standardized,
            arguments: arguments,
            bottleName: bottleName
        )
        items.append(game)
        try save(items)
        return game
    }

    @discardableResult
    public func remove(idOrName query: String) throws -> Bool {
        var items = list()
        let lower = query.lowercased()
        let before = items.count
        items.removeAll {
            $0.id.lowercased() == lower || $0.name.lowercased() == lower
        }
        guard items.count != before else { return false }
        try save(items)
        return true
    }

    public func find(_ query: String) -> CustomGame? {
        let lower = query.lowercased()
        return list().first {
            $0.id.lowercased() == lower || $0.name.lowercased() == lower
        }
    }

    private func save(_ items: [CustomGame]) throws {
        try fileManager.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(items)
        try data.write(to: fileURL, options: .atomic)
    }
}

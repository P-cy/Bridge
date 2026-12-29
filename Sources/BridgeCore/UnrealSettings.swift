import Foundation

/// Reads and writes the standard graphics options of an Unreal Engine game.
///
/// Unreal games keep these in `GameUserSettings.ini` with the same names, so
/// one set of controls works for any of them without a recipe. A game may
/// ignore some options; only those already in its file are offered.
public struct UnrealSettings: Equatable {
    public enum Option: String, CaseIterable, Identifiable {
        case textures = "sg.TextureQuality"
        case shadows = "sg.ShadowQuality"
        case effects = "sg.EffectsQuality"
        case viewDistance = "sg.ViewDistanceQuality"
        case foliage = "sg.FoliageQuality"
        case postProcessing = "sg.PostProcessQuality"
        case antiAliasing = "sg.AntiAliasingQuality"
        case lighting = "sg.GlobalIlluminationQuality"
        case reflections = "sg.ReflectionQuality"
        case shading = "sg.ShadingQuality"

        public var id: String { rawValue }
    }

    static let qualitySection = "ScalabilityGroups"
    static let gameSection = "/Script/Engine.GameUserSettings"
    /// Unreal's own scale: Low, Medium, High, Epic.
    public static let levels = 0...3

    public let file: URL
    public private(set) var values: [Option: Int]
    public private(set) var vsync: Bool?

    /// The settings of the game in `bottle` whose Unreal project is `project`,
    /// or nil when the game has not written them yet.
    public init?(project: String, in bottle: Bottle, fileManager: FileManager = .default) {
        // The project name becomes part of a path.
        guard !project.isEmpty, !project.contains("/"), !project.contains("..") else { return nil }
        let candidates = MKSS(bottle: bottle).userDirectories().flatMap { user in
            ["Windows", "WindowsNoEditor", "WindowsClient"].map {
                user.appendingPathComponent("AppData/Local/\(project)/Saved/Config/\($0)/GameUserSettings.ini")
            }
        }
        // The one the game wrote last is the one it uses.
        func modified(_ url: URL) -> Date {
            (try? fileManager.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast
        }
        guard let file = candidates.filter({ fileManager.fileExists(atPath: $0.path) })
            .max(by: { modified($0) < modified($1) }) else { return nil }
        self.init(file: file)
    }

    init?(file: URL) {
        guard let text = try? IniFile.read(file) else { return nil }
        var found: [Option: Int] = [:]
        for option in Option.allCases {
            if let raw = IniFile.value(of: option.rawValue, in: Self.qualitySection, of: text),
               let number = Int(raw.trimmingCharacters(in: .whitespaces)) {
                found[option] = number
            }
        }
        guard !found.isEmpty else { return nil }
        self.file = file
        values = found
        vsync = IniFile.value(of: "bUseVSync", in: Self.gameSection, of: text)
            .map { $0.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("True") == .orderedSame }
    }

    /// The level every offered option shares, or nil when they differ.
    public var overall: Int? {
        let levels = Set(values.values)
        return levels.count == 1 ? levels.first : nil
    }

    public mutating func set(_ option: Option, to level: Int) throws {
        guard values[option] != nil else { return }
        try write([option: level])
    }

    /// Sets every option the game offers to one level.
    public mutating func setAll(to level: Int) throws {
        try write(values.mapValues { _ in level })
    }

    public mutating func setVSync(_ on: Bool) throws {
        guard vsync != nil else { return }
        let before = try IniFile.read(file)
        try IniFile.write(IniFile.setting("bUseVSync", to: on ? "True" : "False", in: Self.gameSection, of: before), to: file)
        vsync = on
    }

    private mutating func write(_ changes: [Option: Int]) throws {
        var text = try IniFile.read(file)
        for (option, level) in changes {
            let clamped = min(max(level, Self.levels.lowerBound), Self.levels.upperBound)
            text = IniFile.setting(option.rawValue, to: String(clamped), in: Self.qualitySection, of: text)
            values[option] = clamped
        }
        try IniFile.write(text, to: file)
    }
}

import Foundation

/// Which DirectX translation a bottle uses.
public enum GraphicsBackend: String, Codable, CaseIterable {
    /// Wine's built-in OpenGL/Vulkan translation. Always available, slowest.
    case wined3d
    /// D3D10/11 to Metal (open source).
    case dxmt
    /// D3D9/10/11 to Vulkan, which MoltenVK turns into Metal (open source).
    case dxvk
    /// Apple's D3D11/12 to Metal, from the Game Porting Toolkit. Needed for DirectX 12.
    case d3dmetal

    /// Backends in the same family run on compatible Wine versions, so a bottle
    /// can switch between them. D3DMetal runs on the Game Porting Toolkit's own
    /// Wine 7.7, and a bottle made by Wine 11 cannot be opened by Wine 7.7 (or
    /// the reverse) without breaking it.
    public var engineFamily: String {
        switch self {
        case .wined3d, .dxmt, .dxvk: return "wine"
        case .d3dmetal: return "gptk"
        }
    }
}

/// Which build of Wine a bottle runs on.
/// `standard`, `core`, `direct`, and `tuned` are all x86_64 Wine 11 from
/// CrossOver's source (bottles can switch among them). `arm64` is a separate
/// native ARM64 Wine + FEX family and must use its own isolated bottle.
public enum EngineLine: String, Codable, CaseIterable {
    /// Wine built from CrossOver's published source, unchanged.
    case standard
    /// CrossOver's Wine 11 plus three universal zero-pause patches (forked
    /// registry saves, lock-free Unix library loads + msync fd fix +
    /// WINE_GAME_MODE exec hook, win32u font-handle fix). Compatible with both
    /// stock DXMT and D3DMetal 3.0.
    case core
    /// `core` plus Recall's activation/click-stall fix, raw mouselook, audio
    /// hot-swap, and Bridge's surgical `WINEMAC_DIRECT_SCANOUT` Cocoa layer
    /// clearing patch for D3DMetal 3.0 and DXMT. Built in an isolated folder
    /// so `core` stays untouched.
    case direct
    /// The full Recall patch set (including custom Mac driver and DXMT fork).
    case tuned
    /// Experimental native ARM64 Wine + FEX (Mach9 0.4.0 on macOS 26, DX11/DXMT
    /// only; D3DMetal ARM64 requires macOS 27). Isolated engine family.
    case arm64
}

/// Settings stored in `bottle.json` inside each bottle.
public struct BottleConfig: Codable, Equatable {
    public var graphics: GraphicsBackend
    public var engine: EngineLine
    /// Lets games use DLSS, which D3DMetal / DXMT translates to MetalFX.
    public var metalFX: Bool
    /// Turns MetalFX on by itself for games that ship DLSS. False once the
    /// player has set the switch, which then decides.
    public var autoMetalFX: Bool
    /// Optional `D3DM_LOD_BIAS` passed to D3DMetal when `metalFX` is enabled
    /// (e.g. `-0.5` to sharpen upscaled textures; verify visually per game).
    public var metalFXLodBias: Double?
    /// Clears covering Cocoa layers in `winemac.drv` (`WINEMAC_DIRECT_SCANOUT=1`)
    /// so macOS promotes opaque fullscreen Metal views from Composited to Direct.
    /// Requires the `direct` engine.
    public var directScanout: Bool
    /// Windows executable names enabled for Recall raw mouselook (`WINEMAC_MOUSELOOK`).
    public var mouselookExecutables: [String]
    /// Windows executable names (e.g. `Palworld-Win64-Shipping.exe`) that
    /// launch through a macOS Game Mode `.app` bundle when on a patched engine.
    public var gameModeExecutables: [String]
    /// Automatically demote ONLY `steamwebhelper_real.exe` while a game runs
    /// under `bridge steam launch` (saves CPU thermal watts on fanless Air).
    public var autoThrottleWebHelper: Bool
    /// Automatically switch Retina Macs to their native 1:2 display mode (e.g.
    /// 1440x932 on 15" Air), pause Stage Manager, and pass `-nofriendsui` to
    /// Steam while playing, restoring everything automatically on exit.
    public var coolSession: Bool
    /// Turns macOS hot corners off while a game runs (see `HotCorners`).
    public var pauseHotCorners: Bool
    /// Windows runtimes installed in this bottle (e.g. `vcrun2022`, `vcrun2022_x86`).
    public var installedRuntimes: [String]
    /// Player-selected preset IDs per game recipe ID (e.g. `["palworld": "max-smooth"]`).
    public var selectedPresets: [String: String]
    /// Extra environment variables applied to every program in the bottle.
    public var environment: [String: String]
    /// Extra `WINEDLLOVERRIDES` entries, e.g. `["dinput8": "n,b"]`.
    public var dllOverrides: [String: String]

    public init(
        graphics: GraphicsBackend = .wined3d,
        engine: EngineLine = .standard,
        metalFX: Bool = false,
        autoMetalFX: Bool = true,
        metalFXLodBias: Double? = nil,
        directScanout: Bool = false,
        mouselookExecutables: [String] = [],
        gameModeExecutables: [String] = [],
        autoThrottleWebHelper: Bool = true,
        coolSession: Bool = false,
        pauseHotCorners: Bool = false,
        installedRuntimes: [String] = [],
        selectedPresets: [String: String] = [:],
        environment: [String: String] = [:],
        dllOverrides: [String: String] = [:]
    ) {
        self.graphics = graphics
        self.engine = engine
        self.metalFX = metalFX
        self.autoMetalFX = autoMetalFX
        self.metalFXLodBias = metalFXLodBias
        self.directScanout = directScanout
        self.mouselookExecutables = mouselookExecutables
        self.gameModeExecutables = gameModeExecutables
        self.autoThrottleWebHelper = autoThrottleWebHelper
        self.coolSession = coolSession
        self.pauseHotCorners = pauseHotCorners
        self.installedRuntimes = installedRuntimes
        self.selectedPresets = selectedPresets
        self.environment = environment
        self.dllOverrides = dllOverrides
    }

    /// Bottles made before newer keys existed decode with safe defaults.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        graphics = try values.decode(GraphicsBackend.self, forKey: .graphics)
        engine = try values.decodeIfPresent(EngineLine.self, forKey: .engine) ?? .standard
        metalFX = try values.decodeIfPresent(Bool.self, forKey: .metalFX) ?? false
        autoMetalFX = try values.decodeIfPresent(Bool.self, forKey: .autoMetalFX) ?? true
        metalFXLodBias = try values.decodeIfPresent(Double.self, forKey: .metalFXLodBias)
        directScanout = try values.decodeIfPresent(Bool.self, forKey: .directScanout) ?? false
        mouselookExecutables = try values.decodeIfPresent([String].self, forKey: .mouselookExecutables) ?? []
        gameModeExecutables = try values.decodeIfPresent([String].self, forKey: .gameModeExecutables) ?? []
        autoThrottleWebHelper = try values.decodeIfPresent(Bool.self, forKey: .autoThrottleWebHelper) ?? true
        coolSession = try values.decodeIfPresent(Bool.self, forKey: .coolSession) ?? false
        pauseHotCorners = try values.decodeIfPresent(Bool.self, forKey: .pauseHotCorners) ?? false
        installedRuntimes = try values.decodeIfPresent([String].self, forKey: .installedRuntimes) ?? []
        selectedPresets = try values.decodeIfPresent([String: String].self, forKey: .selectedPresets) ?? [:]
        environment = try values.decodeIfPresent([String: String].self, forKey: .environment) ?? [:]
        dllOverrides = try values.decodeIfPresent([String: String].self, forKey: .dllOverrides) ?? [:]
    }
}

/// An isolated fake Windows install: one folder that is the `WINEPREFIX`.
public struct Bottle: Equatable {
    public let name: String
    public let url: URL
    public var config: BottleConfig

    /// The folder Windows programs see as `C:`.
    public var driveC: URL { url.appendingPathComponent("drive_c") }

    /// Wine points the bottle's Documents, Desktop and similar folders at the
    /// Mac's own. Steam looks through them as it starts, so macOS stopped it to
    /// ask the player for access. This gives the bottle folders of its own.
    /// Only for a new bottle: an older one may keep saves behind those links.
    func keepFoldersInside() throws {
        let fm = FileManager.default
        let users = driveC.appendingPathComponent("users")
        for user in try fm.contentsOfDirectory(at: users, includingPropertiesForKeys: nil) {
            for name in ["Desktop", "Documents", "Downloads", "Music", "Pictures", "Videos"] {
                let folder = user.appendingPathComponent(name)
                guard let target = try? fm.destinationOfSymbolicLink(atPath: folder.path),
                      target.hasPrefix("/"), !target.hasPrefix(url.path) else { continue }
                try fm.removeItem(at: folder)
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                // Wine puts the link back if the folder is empty.
                try Data().write(to: folder.appendingPathComponent("desktop.ini"))
            }
        }
    }
    public var logs: URL { url.appendingPathComponent("bridge-logs") }
    var configURL: URL { url.appendingPathComponent("bottle.json") }
}

public struct BottleStore {
    public let root: URL
    let fileManager: FileManager

    public enum StoreError: Error, CustomStringConvertible, Equatable {
        case invalidName(String)
        case alreadyExists(String)
        case notFound(String)

        public var description: String {
            switch self {
            case .invalidName(let name):
                return "Invalid bottle name '\(name)'. Use letters, digits, '-', '_' or '.', not starting with '.'."
            case .alreadyExists(let name): return "Bottle '\(name)' already exists."
            case .notFound(let name): return "Bottle '\(name)' does not exist. Run 'bridge bottle list' to see yours, or 'bridge setup' to create the first one."
            }
        }
    }

    public init(root: URL, fileManager: FileManager = .default) {
        self.root = root
        self.fileManager = fileManager
    }

    /// `~/Library/Application Support/Bridge/Bottles`, or `BRIDGE_BOTTLES` if set.
    public static func `default`(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> BottleStore {
        if let override = environment["BRIDGE_BOTTLES"], !override.isEmpty {
            return BottleStore(root: URL(fileURLWithPath: override))
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return BottleStore(root: support.appendingPathComponent("Bridge/Bottles"))
    }

    static func isValidName(_ name: String) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("."), name.count <= 64 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        return name.unicodeScalars.allSatisfy(allowed.contains)
    }

    func url(for name: String) throws -> URL {
        guard Self.isValidName(name) else { throw StoreError.invalidName(name) }
        return root.appendingPathComponent(name, isDirectory: true)
    }

    /// Creates the bottle folder and its config. Wine fills in the Windows files on first run.
    public func create(_ name: String, config: BottleConfig = BottleConfig()) throws -> Bottle {
        let url = try url(for: name)
        guard !fileManager.fileExists(atPath: url.path) else { throw StoreError.alreadyExists(name) }
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        let bottle = Bottle(name: name, url: url, config: config)
        try save(bottle)
        return bottle
    }

    public func load(_ name: String) throws -> Bottle {
        let url = try url(for: name)
        let configURL = url.appendingPathComponent("bottle.json")
        guard fileManager.fileExists(atPath: configURL.path) else { throw StoreError.notFound(name) }
        let config = try JSONDecoder().decode(BottleConfig.self, from: Data(contentsOf: configURL))
        return Bottle(name: name, url: url, config: config)
    }

    public func save(_ bottle: Bottle) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(bottle.config).write(to: bottle.configURL, options: .atomic)
    }

    public func list() throws -> [Bottle] {
        guard fileManager.fileExists(atPath: root.path) else { return [] }
        return try fileManager.contentsOfDirectory(atPath: root.path)
            .sorted()
            .compactMap { try? load($0) }
    }

    /// Removes the bottle and everything installed in it.
    public func delete(_ name: String) throws {
        let bottle = try load(name)
        try fileManager.removeItem(at: bottle.url)
    }
}

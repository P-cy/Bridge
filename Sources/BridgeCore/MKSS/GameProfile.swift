import Foundation

/// Where a Windows game stores its `.ini` configuration files inside a bottle.
public enum SettingsRoot: Hashable {
    /// `drive_c/users/<user>/Documents/My Games/<folder>`
    case myGames(String)
    /// `drive_c/users/<user>/AppData/Local/<subpath>`
    case localAppData(String)
    /// Relative to the game's install folder under `steamapps/common/<installFolder>/<subpath>`
    case gameFolder(String)
}

/// One setting in a Windows `.ini` file.
public struct IniEdit: Equatable {
    public let root: SettingsRoot
    public let file: String
    public let section: String
    public let key: String
    public let value: String

    public init(root: SettingsRoot, file: String, section: String, key: String, value: String) {
        self.root = root
        self.file = file
        self.section = section
        self.key = key
        self.value = value
    }

    /// Backward-compatible initializer for `Documents/My Games/<folder>`.
    public init(myGamesFolder: String, file: String, section: String, key: String, value: String) {
        self.init(root: .myGames(myGamesFolder), file: file, section: section, key: key, value: value)
    }

    /// Legacy accessor when `root` is `.myGames`.
    public var myGamesFolder: String? {
        if case .myGames(let folder) = root { return folder }
        return nil
    }
}

/// One coherent backend + launch-argument + environment + config combination
/// for a game. Keeping these together prevents mismatches like passing `-dx12`
/// to a DXMT bottle.
public struct GameVariant: Equatable {
    public let id: String
    public let summary: String
    public let backend: GraphicsBackend
    public let metalFX: Bool
    public let launchArguments: [String]
    public let environment: [String: String]
    public let dxmtSettings: [(key: String, value: String)]
    public let iniEdits: [IniEdit]

    public init(
        id: String,
        summary: String,
        backend: GraphicsBackend,
        metalFX: Bool = false,
        launchArguments: [String] = [],
        environment: [String: String] = [:],
        dxmtSettings: [(key: String, value: String)] = [],
        iniEdits: [IniEdit] = []
    ) {
        self.id = id
        self.summary = summary
        self.backend = backend
        self.metalFX = metalFX
        self.launchArguments = launchArguments
        self.environment = environment
        self.dxmtSettings = dxmtSettings
        self.iniEdits = iniEdits
    }

    public static func == (a: GameVariant, b: GameVariant) -> Bool {
        a.id == b.id
            && a.summary == b.summary
            && a.backend == b.backend
            && a.metalFX == b.metalFX
            && a.launchArguments == b.launchArguments
            && a.environment == b.environment
            && a.iniEdits == b.iniEdits
            && a.dxmtSettings.count == b.dxmtSettings.count
            && zip(a.dxmtSettings, b.dxmtSettings).allSatisfy { $0.key == $1.key && $0.value == $1.value }
    }
}

/// How MKSS sets up one game for the best frame rate and steadiest frames.
///
/// Measured profiles (`isMeasured == true`) contain only settings verified on
/// this Mac (see `docs/mkss.md`). Unmeasured candidate profiles require
/// `--experimental` until benchmarked on real game runs.
public struct GameProfile: Equatable {
    /// Short name used on the command line, e.g. `skyrimse`, `palworld`.
    public let id: String
    public let title: String
    public let steamAppID: Int
    /// Folder under `steamapps/common`.
    public let installFolder: String
    /// Main launcher executable relative to `installFolder`.
    public let executable: String
    /// Actual game binary that renders the window (for UE games, often under
    /// `Binaries/Win64/*-Shipping.exe`). Defaults to `executable`.
    public let processExecutable: String
    /// Whether this profile's numbers have been measured on this Mac.
    public let isMeasured: Bool
    /// The default backend that runs the game.
    public let backend: GraphicsBackend
    /// Fixes for bugs in the game's own code that only show up on Metal.
    public let patches: [BytePatch]
    /// Written to `dxmt.conf` next to the game (legacy) or bottle-scoped DXMT config.
    public let dxmtSettings: [(key: String, value: String)]
    /// Changes to the game's own settings files.
    public let iniEdits: [IniEdit]
    /// Named tuning variants (e.g. DX11/DXMT vs DX12/D3DMetal).
    public let variants: [GameVariant]
    /// Whether `1080p` display unlock (`RetinaMode=Y` + `EmulateModeset=Y`) is recommended.
    public let recommends1080pDisplay: Bool
    /// Settings for a game that has none yet, so a new player starts full screen
    /// at the right size. `{width}` and `{height}` stand for the Mac's screen.
    public let firstStartEdits: [IniEdit]
    /// Settings written before every start, whatever picture quality the player
    /// chose. Only for things nobody would want to choose.
    public let everyStartEdits: [IniEdit]
    /// Settings files that are copied from a file next to the game when missing.
    public let iniTemplates: [String: String]

    public init(
        id: String,
        title: String,
        steamAppID: Int,
        installFolder: String,
        executable: String,
        processExecutable: String? = nil,
        isMeasured: Bool = true,
        backend: GraphicsBackend,
        patches: [BytePatch] = [],
        dxmtSettings: [(key: String, value: String)] = [],
        iniEdits: [IniEdit] = [],
        variants: [GameVariant] = [],
        recommends1080pDisplay: Bool = false,
        firstStartEdits: [IniEdit] = [],
        everyStartEdits: [IniEdit] = [],
        iniTemplates: [String: String] = [:]
    ) {
        self.id = id
        self.title = title
        self.steamAppID = steamAppID
        self.installFolder = installFolder
        self.executable = executable
        self.processExecutable = processExecutable ?? executable
        self.isMeasured = isMeasured
        self.backend = backend
        self.patches = patches
        self.dxmtSettings = dxmtSettings
        self.iniEdits = iniEdits
        self.variants = variants
        self.recommends1080pDisplay = recommends1080pDisplay
        self.firstStartEdits = firstStartEdits
        self.everyStartEdits = everyStartEdits
        self.iniTemplates = iniTemplates
    }

    /// Filename only (e.g. `Palworld-Win64-Shipping.exe`) for Game Mode and DXMT section headers.
    public var processExecutableName: String {
        URL(fileURLWithPath: processExecutable).lastPathComponent
    }

    public func variant(named id: String?) -> GameVariant? {
        guard let id, !id.isEmpty else { return variants.first }
        return variants.first { $0.id.caseInsensitiveCompare(id) == .orderedSame }
    }

    public static func == (a: GameProfile, b: GameProfile) -> Bool { a.id == b.id }
}

extension GameProfile {
    /// Profiles with verified benchmark numbers on this Mac.
    public static let measured: [GameProfile] = [palworld, skyrimSE]

    /// All profiles, including experimental unmeasured candidates.
    public static let all: [GameProfile] = [skyrimSE, palworld]

    public static func named(_ id: String) -> GameProfile? {
        all.first { $0.id == id.lowercased() }
    }

    /// The Elder Scrolls V: Skyrim Special Edition (1.6.1170 / 1.7.104).
    ///
    /// - D3DMetal: same speed as DXMT but steadier (docs/mkss.md). DXMT is what
    ///   runs where D3DMetal is not available, before macOS 26.
    /// - The game releases three Direct3D objects twice when it sets up audio;
    ///   DXVK survives that, Metal backends crash. The four jumps skip the
    ///   duplicate releases (offsets from github.com/CleversonBamberg/skyrim-mac).
    /// - On DXMT, a frame cap of 60 so Metal paces frames evenly instead of
    ///   alternating 16 and 33 ms frames.
    /// - The Bethesda logo video at start-up never finishes here, and the main
    ///   menu shows no buttons until it does. `sIntroSequence=1` skips it.
    public static let skyrimSE = GameProfile(
        id: "skyrimse",
        title: "The Elder Scrolls V: Skyrim Special Edition",
        steamAppID: 489830,
        installFolder: "Skyrim Special Edition",
        executable: "SkyrimSE.exe",
        isMeasured: true,
        backend: .d3dmetal,
        patches: [0x100e5b8, 0x100e5c6, 0x100e5f3, 0x100f290].map {
            BytePatch(offset: $0, original: [0x74, 0x06, 0x48, 0x8b, 0x01, 0xff, 0x50, 0x10], replacement: [0xeb])
        },
        dxmtSettings: [("d3d11.preferredMaxFrameRate", "60")],
        // The built-in dynamic resolution (bEnableAutoDynamicResolution) was
        // tried and made heavy scenes slower: GPU 21.3 -> 26.9 ms.
        iniEdits: [
            IniEdit(myGamesFolder: "Skyrim Special Edition", file: "Skyrim.ini",
                    section: "General", key: "sIntroSequence", value: "1"),
            // Skyrim.ini is made from this file on the first start.
            IniEdit(root: .gameFolder(""), file: "Skyrim_Default.ini",
                    section: "General", key: "sIntroSequence", value: "1"),
        ],
        variants: [
            GameVariant(id: "medium", summary: "Skyrim's own Medium settings (smoothest)",
                        backend: .d3dmetal, iniEdits: skyrimQuality { $0.medium }),
            GameVariant(id: "high", summary: "Skyrim's own High settings",
                        backend: .d3dmetal, iniEdits: skyrimQuality { $0.high }),
            GameVariant(id: "ultra", summary: "Skyrim's own Ultra settings",
                        backend: .d3dmetal, iniEdits: skyrimQuality { $0.ultra }),
        ],
        // The launcher would pick a 1920x1080 window, larger than most MacBook screens.
        firstStartEdits: skyrimQuality { $0.medium } + [
            ("iSize W", "{width}"), ("iSize H", "{height}"), ("bFull Screen", "1"), ("bBorderless", "1"),
            ("iVSyncPresentInterval", "1"),
        ].map {
            IniEdit(myGamesFolder: "Skyrim Special Edition", file: "SkyrimPrefs.ini",
                    section: "Display", key: $0.0, value: $0.1)
        } + [
            // The launcher replaces everything above if this is not the graphics
            // card it sees, which is this one for Wine on any Apple chip.
            IniEdit(myGamesFolder: "Skyrim Special Edition", file: "SkyrimPrefs.ini",
                    section: "Launcher", key: "sD3DDevice", value: "\"NVIDIA GeForce 8800 GTX\""),
        ],
        iniTemplates: ["Skyrim.ini": "Skyrim_Default.ini"]
    )

    private typealias SkyrimOption = (section: String, key: String, medium: String, high: String, ultra: String)

    /// The values behind Medium, High and Ultra in Skyrim's own launcher.
    private static let skyrimOptions: [SkyrimOption] = [
        ("General", "uLargeRefLODGridSize", "7", "9", "11"),
        ("Display", "iShadowMapResolution", "2048", "2048", "4096"),
        ("Display", "iNumFocusShadow", "2", "4", "4"),
        ("Display", "fShadowDistance", "3000", "8000", "10000"),
        ("Display", "bVolumetricLightingEnable", "1", "1", "1"),
        ("Display", "iVolumetricLightingQuality", "1", "1", "2"),
        ("Display", "bScreenSpaceReflectionEnabled", "1", "1", "1"),
        ("Display", "bSAOEnable", "1", "1", "1"),
        ("Display", "bUsePrecipitationOcclusion", "1", "1", "1"),
        ("Display", "bEnableImprovedSnow", "1", "1", "1"),
        ("Display", "bEnableProjecteUVDiffuseNormals", "1", "1", "1"),
        ("Display", "bToggleSparkles", "1", "1", "1"),
        ("Display", "bIBLFEnable", "1", "1", "1"),
        ("Display", "bUse64bitsHDRRenderTarget", "0", "0", "1"),
        ("Display", "fMeshLODLevel1FadeDist", "6000", "999999", "999999"),
        ("Display", "fMeshLODLevel2FadeDist", "3000", "999999", "999999"),
        ("Display", "bUseTAA", "1", "1", "1"),
        ("Display", "bFXAAEnabled", "0", "0", "0"),
        ("Decals", "bDecals", "1", "1", "1"),
        ("Decals", "bSkinnedDecals", "1", "1", "1"),
        ("Decals", "uMaxDecals", "100", "1000", "1000"),
        ("Decals", "uMaxSkinDecals", "35", "100", "100"),
        ("Decals", "iMaxDecalsPerFrame", "10", "100", "100"),
        ("Decals", "iMaxSkinDecalsPerFrame", "3", "25", "25"),
        ("ImageSpace", "bDoDepthOfField", "1", "1", "1"),
        ("ImageSpace", "bLensFlare", "1", "1", "1"),
        ("LOD", "fLODFadeOutMultObjects", "7", "9", "30"),
        ("LOD", "fLODFadeOutMultActors", "7", "9", "15"),
        ("LOD", "fLODFadeOutMultItems", "3", "6", "10"),
        ("Grass", "fGrassStartFadeDistance", "2300", "7000", "7000"),
        ("TerrainManager", "fTreeLoadDistance", "75000", "75000", "75000"),
        ("TerrainManager", "fBlockLevel0Distance", "20000", "35000", "60000"),
        ("TerrainManager", "fBlockLevel1Distance", "32000", "70000", "90000"),
        ("TerrainManager", "fBlockMaximumDistance", "100000", "250000", "250000"),
        ("TerrainManager", "fSplitDistanceMult", "1.1", "1.5", "1.5"),
    ]

    private static func skyrimQuality(_ level: (SkyrimOption) -> String) -> [IniEdit] {
        skyrimOptions.map {
            IniEdit(myGamesFolder: "Skyrim Special Edition", file: "SkyrimPrefs.ini",
                    section: $0.section, key: $0.key, value: level($0))
        }
    }

    /// Palworld (1.1.1+, Unreal Engine 5, Steam AppID 1623730).
    ///
    /// Measured on Apple M3 (16 GB unified memory) with D3DMetal 3.0 + MetalFX.
    /// - Explicit `-dx11` vs `-dx12` paired with DXMT vs D3DMetal 3.0.
    /// - Config files live under `%LOCALAPPDATA%\Pal\Saved\Config\Windows`.
    /// - Pair with `bridge display set <bottle> 1080p` + Exclusive Fullscreen
    ///   1920x1080 in-game to unlock 1080p on Retina MacBook Air panels.
    public static let palworld = GameProfile(
        id: "palworld",
        title: "Palworld",
        steamAppID: 1623730,
        installFolder: "Palworld",
        executable: "Palworld.exe",
        processExecutable: "Pal/Binaries/Win64/Palworld-Win64-Shipping.exe",
        isMeasured: true,
        backend: .d3dmetal,
        variants: [
            GameVariant(
                id: "dx11-dxmt",
                summary: "DX11 on DXMT v0.81 + DLSS-to-MetalFX temporal upscaling (recommended first test; also works with Palworld 1.1 native FSR)",
                backend: .dxmt,
                metalFX: true,
                launchArguments: ["-dx11"],
                environment: [:]
            ),
            GameVariant(
                id: "dx11-dxmt-spatial",
                summary: "DX11 on DXMT v0.81 + MetalFX Spatial Swapchain (set game to 1280x720 -> 1.5x upscale to 1920x1080, no NVIDIA spoofing)",
                backend: .dxmt,
                metalFX: false,
                launchArguments: ["-dx11"],
                environment: ["DXMT_METALFX_SPATIAL_SWAPCHAIN": "1"],
                dxmtSettings: [("d3d11.metalSpatialUpscaleFactor", "1.5")]
            ),
            GameVariant(
                id: "dx12-d3dmetal",
                summary: "DX12 on D3DMetal 3.0 + DLSS-to-MetalFX (enables hardware scheduling for experimental Frame Interpolation)",
                backend: .d3dmetal,
                metalFX: true,
                launchArguments: ["-dx12"],
                environment: [:]
            ),
            GameVariant(
                id: "dx12-d3dmetal-nodxr",
                summary: "DX12 on D3DMetal 3.0 + DLSS-to-MetalFX with DXR ray-tracing disabled (A/B test vs dx12-d3dmetal on M3)",
                backend: .d3dmetal,
                metalFX: true,
                launchArguments: ["-dx12"],
                environment: ["D3DM_SUPPORT_DXR": "0"]
            ),
            GameVariant(
                id: "dx11-dxmt-lowfog",
                summary: "DX11 on DXMT v0.81 + MetalFX + Engine.ini disabling VolumetricFog/Cloud (use only after confirming Engine.ini works)",
                backend: .dxmt,
                metalFX: true,
                launchArguments: ["-dx11"],
                environment: [:],
                iniEdits: [
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricFog", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricCloud", value: "0"),
                ]
            ),
            GameVariant(
                id: "dx12-sharp-maxfps",
                summary: "Max FPS + Crisp: D3DMetal 3.0 + DLSS->MetalFX Performance + Anisotropy 16x + Sharpen 0.75 + High Textures (2200MB pool)",
                backend: .d3dmetal,
                metalFX: true,
                launchArguments: ["-dx12"],
                environment: ["D3DM_SUPPORT_DXR": "0"],
                iniEdits: [
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.TextureQuality", value: "2"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "DLSSMode", value: "Performance"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "FSRMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "FSRFrameGenerationMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.WarnOfBadDrivers", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.MaxAnisotropy", value: "16"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Tonemapper.Sharpen", value: "0.75"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.SceneColorFringeQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.FilmGrain", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricFog", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricCloud", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "grass.DensityScale", value: "0.35"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "foliage.DensityScale", value: "0.5"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Streaming.PoolSize", value: "2200"),
                ]
            ),
            GameVariant(
                id: "dx12-pretty-fast",
                summary: "High Visuals + Fast: D3DMetal 3.0 + DLSS->MetalFX Balanced + High Textures + Medium ViewDistance + Crisp 1024px Near Shadows",
                backend: .d3dmetal,
                metalFX: true,
                launchArguments: ["-dx12"],
                environment: ["D3DM_SUPPORT_DXR": "0"],
                iniEdits: [
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.TextureQuality", value: "2"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.ViewDistanceQuality", value: "2"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.ShadowQuality", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "DLSSMode", value: "Balanced"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "FSRMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "FSRFrameGenerationMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.WarnOfBadDrivers", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.MaxAnisotropy", value: "16"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Tonemapper.Sharpen", value: "0.75"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.SceneColorFringeQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.FilmGrain", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricFog", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricCloud", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.MaxResolution", value: "1024"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.MaxCSMResolution", value: "1024"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.CSM.MaxCascades", value: "2"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.DistanceScale", value: "0.65"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "grass.DensityScale", value: "0.35"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "foliage.DensityScale", value: "0.5"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Streaming.PoolSize", value: "2200"),
                ]
            ),
            GameVariant(
                id: "dx12-fsr-framegen",
                summary: "Experimental: D3DMetal 3.0 + AMD FSR Balanced + AMD FSR Frame Gen DX12 (can judder on 60Hz displays when base FPS < 60)",
                backend: .d3dmetal,
                metalFX: false,
                launchArguments: ["-dx12"],
                environment: ["D3DM_SUPPORT_DXR": "0"],
                iniEdits: [
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.TextureQuality", value: "2"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.ViewDistanceQuality", value: "2"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.ShadowQuality", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "DLSSMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "DLSSFrameGenerationMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "FSRMode", value: "Balanced"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "FSRFrameGenerationMode", value: "On"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.WarnOfBadDrivers", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.MaxAnisotropy", value: "16"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Tonemapper.Sharpen", value: "0.75"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.SceneColorFringeQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.FilmGrain", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricFog", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricCloud", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.MaxResolution", value: "1024"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.MaxCSMResolution", value: "1024"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.CSM.MaxCascades", value: "2"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.DistanceScale", value: "0.65"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "grass.DensityScale", value: "0.35"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "foliage.DensityScale", value: "0.5"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Streaming.PoolSize", value: "2200"),
                ]
            ),
            GameVariant(
                id: "dx12-max-smooth",
                summary: "Max Smoothness for Dense Bases/Forests/Villages (no zoom, non-clay): D3DMetal 3.0 + DLSS->MetalFX Performance + VSync OFF + 60fps cap (no 60<->30 stutter) + Medium Textures + Aniso 16x + Sharpen 0.85 + Shadow/LOD/Foliage/Light culling + 1000MB pool",
                backend: .d3dmetal,
                metalFX: true,
                launchArguments: ["-dx12"],
                environment: ["D3DM_SUPPORT_DXR": "0"],
                iniEdits: [
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Engine.GameUserSettings", key: "bUseVSync", value: "False"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Engine.GameUserSettings", key: "FrameRateLimit", value: "60.000000"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.TextureQuality", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.ViewDistanceQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.ShadowQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.EffectsQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.FoliageQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.ShadingQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "DLSSMode", value: "Performance"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "DLSSFrameGenerationMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "FSRMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "FSRFrameGenerationMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "ReflexMode", value: "Off"),
                    // Anti-popup & crisp non-clay image
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.WarnOfBadDrivers", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.MaxAnisotropy", value: "16"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Tonemapper.Sharpen", value: "0.85"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.SceneColorFringeQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.FilmGrain", value: "0"),
                    // Cut dynamic shadow double-rendering & heavy UE5 lighting passes
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.ShadowQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.Virtual.Enable", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.ContactShadows", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.DistanceFieldShadowing", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.DistanceFieldAO", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.DynamicGlobalIlluminationMethod", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Lumen.DiffuseIndirect.Allow", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricFog", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricCloud", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.AmbientOcclusionLevels", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.BloomQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.SSR.Quality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.RefractionQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.TranslucencyLightingVolumeDim", value: "16"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.MaterialQualityLevel", value: "0"),
                    // Dense Pals, forests & villages draw-call / LOD culling
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.SkeletalMeshLODBias", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.ParticleLODBias", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.ViewDistanceScale", value: "0.65"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.StaticMeshLODDistanceScale", value: "1.5"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.DetailMode", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.LightMaxDrawDistanceScale", value: "0.5"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "foliage.LODDistanceScale", value: "0.5"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "foliage.DensityScale", value: "0.25"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "grass.DensityScale", value: "0.15"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "grass.CullDistanceScale", value: "0.5"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.LandscapeLODDistributionScale", value: "0.5"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Streaming.PoolSize", value: "1000"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "/Script/FFXFSRSettings.FFXFSRSettings", key: "r.FidelityFX.FI.OverrideSwapChainDX12", value: "False"),
                ]
            ),
            GameVariant(
                id: "dx12-sharp-60",
                summary: "Sweet Spot 60Hz (normal desktop, no zoom): D3DMetal 3.0 + DLSS->MetalFX Performance + High Textures + Anisotropy 16x + Sharpen 0.85 + light 512px near shadows + SSAO contact depth + subtle bloom + VSync ON + 1500MB pool + no NVIDIA popup",
                backend: .d3dmetal,
                metalFX: true,
                launchArguments: ["-dx12"],
                environment: ["D3DM_SUPPORT_DXR": "0"],
                iniEdits: [
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Engine.GameUserSettings", key: "bUseVSync", value: "True"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.TextureQuality", value: "2"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.ViewDistanceQuality", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.ShadowQuality", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.EffectsQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.FoliageQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "DLSSMode", value: "Performance"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "DLSSFrameGenerationMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "FSRMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "FSRFrameGenerationMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "ReflexMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.WarnOfBadDrivers", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.MaxAnisotropy", value: "16"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Tonemapper.Sharpen", value: "0.85"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.SceneColorFringeQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.FilmGrain", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricFog", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricCloud", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.SSR.Quality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.AmbientOcclusionLevels", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.AmbientOcclusionRadiusScale", value: "0.8"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.BloomQuality", value: "2"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.MaxResolution", value: "512"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.MaxCSMResolution", value: "512"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.CSM.MaxCascades", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.DistanceScale", value: "0.45"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.RadiusThreshold", value: "0.06"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "grass.DensityScale", value: "0.35"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "foliage.DensityScale", value: "0.5"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Streaming.PoolSize", value: "1500"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "/Script/FFXFSRSettings.FFXFSRSettings", key: "r.FidelityFX.FI.OverrideSwapChainDX12", value: "False"),
                ]
            ),
            GameVariant(
                id: "dx12-cool-shadows",
                summary: "Cool + Shadows & Depth 60Hz (pair with 'bridge cool <bottle> on'): Native 1:2 Retina (1440x932 on 15\" Air) + DLSS->MetalFX Performance + crisp 1024px 2-cascade shadows + SSAO contact depth + subtle bloom + Medium effects/foliage + High Textures + VSync ON",
                backend: .d3dmetal,
                metalFX: true,
                launchArguments: ["-dx12"],
                environment: ["D3DM_SUPPORT_DXR": "0"],
                iniEdits: [
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Engine.GameUserSettings", key: "bUseVSync", value: "True"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.TextureQuality", value: "2"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.ViewDistanceQuality", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.ShadowQuality", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.EffectsQuality", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.FoliageQuality", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "DLSSMode", value: "Performance"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "DLSSFrameGenerationMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "FSRMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "FSRFrameGenerationMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "ReflexMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.WarnOfBadDrivers", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.MaxAnisotropy", value: "16"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Tonemapper.Sharpen", value: "0.75"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.SceneColorFringeQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.FilmGrain", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricFog", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricCloud", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.SSR.Quality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.AmbientOcclusionLevels", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.AmbientOcclusionRadiusScale", value: "0.8"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.BloomQuality", value: "2"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.MaxResolution", value: "1024"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.MaxCSMResolution", value: "1024"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.CSM.MaxCascades", value: "2"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.DistanceScale", value: "0.65"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.RadiusThreshold", value: "0.05"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "grass.DensityScale", value: "0.55"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "foliage.DensityScale", value: "0.65"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Streaming.PoolSize", value: "1500"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "/Script/FFXFSRSettings.FFXFSRSettings", key: "r.FidelityFX.FI.OverrideSwapChainDX12", value: "False"),
                ]
            ),
            GameVariant(
                id: "dx12-cool-sharp",
                summary: "Cool + Sharp 60Hz (pair with 'bridge cool <bottle> on'): Native 1:2 Retina display + D3DMetal 3.0 + DLSS->MetalFX Balanced + VSync ON + High Textures + Anisotropy 16x + Sharpen 0.75 + 1500MB pool + no NVIDIA popup",
                backend: .d3dmetal,
                metalFX: true,
                launchArguments: ["-dx12"],
                environment: ["D3DM_SUPPORT_DXR": "0"],
                iniEdits: [
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Engine.GameUserSettings", key: "bUseVSync", value: "True"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.TextureQuality", value: "2"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.ViewDistanceQuality", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.ShadowQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "DLSSMode", value: "Balanced"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "DLSSFrameGenerationMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "FSRMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "FSRFrameGenerationMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "ReflexMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.WarnOfBadDrivers", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.MaxAnisotropy", value: "16"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Tonemapper.Sharpen", value: "0.75"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.SceneColorFringeQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.FilmGrain", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricFog", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricCloud", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.MaxResolution", value: "512"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.MaxCSMResolution", value: "512"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.CSM.MaxCascades", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.DistanceScale", value: "0.5"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "grass.DensityScale", value: "0.35"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "foliage.DensityScale", value: "0.5"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Streaming.PoolSize", value: "1500"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "/Script/FFXFSRSettings.FFXFSRSettings", key: "r.FidelityFX.FI.OverrideSwapChainDX12", value: "False"),
                ]
            ),
            GameVariant(
                id: "dx12-smooth-pretty",
                summary: "Balanced 60Hz (normal desktop): D3DMetal 3.0 + DLSS->MetalFX Performance + VSync ON + High Textures + Anisotropy 16x + Sharpen 0.85 + 1200MB pool + no NVIDIA popup",
                backend: .d3dmetal,
                metalFX: true,
                launchArguments: ["-dx12"],
                environment: ["D3DM_SUPPORT_DXR": "0"],
                iniEdits: [
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Engine.GameUserSettings", key: "bUseVSync", value: "True"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.TextureQuality", value: "2"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.ViewDistanceQuality", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.ShadowQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.EffectsQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.FoliageQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "DLSSMode", value: "Performance"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "DLSSFrameGenerationMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "FSRMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "FSRFrameGenerationMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "ReflexMode", value: "Off"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.WarnOfBadDrivers", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.MaxAnisotropy", value: "16"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Tonemapper.Sharpen", value: "0.85"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.SceneColorFringeQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.FilmGrain", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricFog", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricCloud", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.AmbientOcclusionLevels", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.BloomQuality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.SSR.Quality", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.MaxResolution", value: "512"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.MaxCSMResolution", value: "512"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.CSM.MaxCascades", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.DistanceScale", value: "0.5"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Shadow.RadiusThreshold", value: "0.06"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "grass.DensityScale", value: "0.35"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "foliage.DensityScale", value: "0.5"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Streaming.PoolSize", value: "1200"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "/Script/FFXFSRSettings.FFXFSRSettings", key: "r.FidelityFX.FI.OverrideSwapChainDX12", value: "False"),
                ]
            ),
            GameVariant(
                id: "dx12-thermal60",
                summary: "Cool 60Hz Pacer: dx12-pretty-fast + FrameRateLimit=60 + Reflex On for long cool fanless Air sessions",
                backend: .d3dmetal,
                metalFX: true,
                launchArguments: ["-dx12"],
                environment: ["D3DM_SUPPORT_DXR": "0"],
                iniEdits: [
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Engine.GameUserSettings", key: "FrameRateLimit", value: "60.000000"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.TextureQuality", value: "2"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.ViewDistanceQuality", value: "2"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "ScalabilityGroups", key: "sg.ShadowQuality", value: "1"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "DLSSMode", value: "Balanced"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "GameUserSettings.ini",
                            section: "/Script/Pal.PalGameLocalSettings", key: "ReflexMode", value: "On"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.WarnOfBadDrivers", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.MaxAnisotropy", value: "16"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Tonemapper.Sharpen", value: "0.75"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricFog", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.VolumetricCloud", value: "0"),
                    IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                            section: "SystemSettings", key: "r.Streaming.PoolSize", value: "2200"),
                ]
            ),
        ],
        recommends1080pDisplay: false,
        // The game asks for texture memory in pieces of 64 MB plus a little, and
        // D3DMetal hands memory out in blocks of 256 MB that it never gives back.
        // Only three such pieces fit in a block, so a fifth of it is lost. Below
        // 64 MB the game asks for each texture by itself, which packs tightly.
        // Working memory for effects comes in pieces of 128 MB, and each of those
        // takes a whole block. The game still asks for more when one effect needs it.
        everyStartEdits: [
            "d3d12.PoolAllocator.ReadOnlyTextureVRAMPoolSize",
            "d3d12.PoolAllocator.ReadOnlyTextureMaxAllocationSize",
            "RHI.TransientAllocator.MinimumHeapSize",
        ].map {
            IniEdit(root: .localAppData("Pal/Saved/Config/Windows"), file: "Engine.ini",
                    section: "SystemSettings", key: $0, value: "60")
        }
    )
}

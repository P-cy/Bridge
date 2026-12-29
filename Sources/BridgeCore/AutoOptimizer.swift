import Foundation

/// Automatically inspects any installed Windows game folder (Steam, Epic, or
/// standalone `.exe`) to detect its graphics API, game engine, upscaler DLLs,
/// required Windows runtimes, and kernel anti-cheat without needing a manual
/// JSON recipe.
public enum AutoOptimizer {
    public enum DetectedEngine: String, Codable, Equatable {
        case unreal = "Unreal Engine"
        case unity = "Unity"
        case godot = "Godot"
        case unknown = "Unknown"
    }

    public enum DetectedGraphicsAPI: String, Codable, Equatable, Hashable {
        case dx12 = "DirectX 12"
        case dx11 = "DirectX 11"
        case dx9 = "DirectX 9"
        case vulkan = "Vulkan"
        case openGL = "OpenGL"
    }

    public struct DetectedAntiCheat: Equatable, Hashable {
        public let name: String
        public let note: String

        public func asAntiCheatEntry(appID: Int, gameName: String) -> AntiCheatEntry {
            AntiCheatEntry(
                steamAppID: appID,
                name: gameName,
                antiCheat: name,
                blocksMacOS: true,
                note: note
            )
        }
    }

    public struct Analysis: Equatable {
        public let engine: DetectedEngine
        public let unrealProjectName: String?
        public let graphicsAPIs: [DetectedGraphicsAPI]
        public let hasDLSS: Bool
        public let hasFSR: Bool
        public let antiCheat: DetectedAntiCheat?
        public let requiredRuntimes: [WindowsRuntime]
        public let recommendedBackend: GraphicsBackend
        public let recommendMetalFX: Bool
        public let scannedExecutables: [String]

        public var summary: String {
            var parts: [String] = []
            if engine != .unknown { parts.append(engine.rawValue) }
            if !graphicsAPIs.isEmpty {
                parts.append(graphicsAPIs.map(\.rawValue).joined(separator: "/"))
            }
            if hasDLSS { parts.append("DLSS") }
            if hasFSR { parts.append("FSR") }
            parts.append("recommended: \(recommendedBackend.rawValue)\(recommendMetalFX ? "+metalfx" : "")")
            if let ac = antiCheat {
                parts.append("anti-cheat: \(ac.name)")
            }
            return parts.joined(separator: ", ")
        }
    }

    /// Inspects a game's installation folder (or a single executable file) and
    /// returns detected engine, APIs, runtimes, upscalers, and anti-cheat.
    public static func analyze(
        path: URL,
        fileManager: FileManager = .default,
        maxEntries: Int = 2000
    ) -> Analysis {
        var isDir: ObjCBool = false
        let exists = fileManager.fileExists(atPath: path.path, isDirectory: &isDir)
        guard exists else {
            return Analysis(
                engine: .unknown,
                unrealProjectName: nil,
                graphicsAPIs: [],
                hasDLSS: false,
                hasFSR: false,
                antiCheat: nil,
                requiredRuntimes: [],
                recommendedBackend: .dxmt,
                recommendMetalFX: false,
                scannedExecutables: []
            )
        }

        let rootDir = (isDir.boolValue ? path : path.deletingLastPathComponent()).resolvingSymlinksInPath()
        var exeURLs: [URL] = []
        if !isDir.boolValue && path.pathExtension.lowercased() == "exe" {
            exeURLs.append(path)
        }

        // Guard against scanning huge shared user folders (e.g. ~/Downloads/Game.exe)
        // when given a standalone executable sitting directly in a shared folder.
        let home = fileManager.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
        let sharedUserFolders: Set<String> = [
            home.path,
            home.appendingPathComponent("Downloads").path,
            home.appendingPathComponent("Desktop").path,
            home.appendingPathComponent("Documents").path,
            "/Applications",
            "/tmp",
            "/private/tmp",
        ]
        let shouldScanTree = isDir.boolValue || !sharedUserFolders.contains(rootDir.path)

        var lowerFileNames: Set<String> = []
        var lowerDirNames: Set<String> = []
        var hasUnityDataStructure = false
        var unrealProject: String?
        var hasUnrealEngineFolder = false

        let rootDepth = rootDir.pathComponents.count
        if shouldScanTree, let enumerator = fileManager.enumerator(
            at: rootDir,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) {
            var seen = 0
            for case let url as URL in enumerator {
                seen += 1
                if seen > maxEntries { break }
                let depth = url.resolvingSymlinksInPath().pathComponents.count - rootDepth
                if depth > 9 {
                    enumerator.skipDescendants()
                    continue
                }
                let name = url.lastPathComponent
                let lower = name.lowercased()
                let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if vals?.isDirectory == true {
                    lowerDirNames.insert(lower)
                    if depth == 1 && lower == "engine" {
                        hasUnrealEngineFolder = true
                    }
                    if lower.hasSuffix("_data") {
                        let gm = url.appendingPathComponent("globalgamemanagers")
                        let managed = url.appendingPathComponent("Managed")
                        if fileManager.fileExists(atPath: gm.path) || fileManager.fileExists(atPath: managed.path) {
                            hasUnityDataStructure = true
                        }
                    }
                    // Skip huge asset/content trees so scanning stays fast even on 100 GB games.
                    if lower == "content" || lower == "paks" || lower == "movies"
                        || lower == "audio" || lower == "textures" || lower == "saved"
                        || lower == "localization" || lower == "locales" || lower == "assets"
                    {
                        enumerator.skipDescendants()
                    }
                    continue
                }

                lowerFileNames.insert(lower)

                if lower.hasSuffix("-win64-shipping.exe") {
                    // Settings live under the project's name, which is its folder:
                    // Pal/Binaries/Win64/Palworld-Win64-Shipping.exe belongs to "Pal".
                    let binaries = url.deletingLastPathComponent().deletingLastPathComponent()
                    let folder = binaries.deletingLastPathComponent().lastPathComponent
                    let project = binaries.lastPathComponent.lowercased() == "binaries" && folder.lowercased() != "engine"
                        ? folder
                        : String(name.dropLast("-Win64-Shipping.exe".count))
                    if !project.isEmpty { unrealProject = unrealProject ?? project }
                    exeURLs.append(url)
                } else if lower.hasSuffix(".exe") {
                    let size = vals?.fileSize ?? 0
                    // Skip tiny crash reporters / uninstallers / redistributables when picking PE targets.
                    let ignored = lower.contains("unins")
                        || lower.contains("crash")
                        || lower.contains("vcredist")
                        || lower.contains("dxsetup")
                        || lower.contains("redist")
                    if !ignored && size >= 512 && exeURLs.count < 8 {
                        exeURLs.append(url)
                    }
                }
            }
        }

        // Deduplicate executables and parse PE import tables (tracking PE32 vs PE32+).
        var uniqueExes: [URL] = []
        var seenPaths: Set<String> = []
        for exe in exeURLs where seenPaths.insert(exe.standardizedFileURL.path).inserted {
            uniqueExes.append(exe)
        }

        var importedDLLs64: Set<String> = []
        var importedDLLs32: Set<String> = []
        for exe in uniqueExes {
            let parsed = parsePEInfo(at: exe)
            if parsed.is64Bit {
                importedDLLs64.formUnion(parsed.imports)
            } else {
                importedDLLs32.formUnion(parsed.imports)
            }
        }
        let importedDLLs = importedDLLs64.union(importedDLLs32)

        // 1. Detect game engine.
        let engine: DetectedEngine
        if unrealProject != nil || (hasUnrealEngineFolder && lowerDirNames.contains("binaries")) {
            engine = .unreal
        } else if lowerFileNames.contains("unityplayer.dll") || hasUnityDataStructure {
            engine = .unity
        } else if lowerFileNames.contains(where: { $0.hasPrefix("godot") && $0.hasSuffix(".pck") }) {
            engine = .godot
        } else {
            engine = .unknown
        }

        // 2. Detect graphics APIs from PE imports and bundled binaries.
        var apis: [DetectedGraphicsAPI] = []
        let allSignals = importedDLLs.union(lowerFileNames)
        if allSignals.contains("d3d12.dll") || allSignals.contains("d3d12core.dll") {
            apis.append(.dx12)
        }
        if allSignals.contains("d3d11.dll") || allSignals.contains("d3d10core.dll") {
            apis.append(.dx11)
        }
        if allSignals.contains("d3d9.dll") {
            apis.append(.dx9)
        }
        if allSignals.contains("vulkan-1.dll") {
            apis.append(.vulkan)
        }
        if importedDLLs.contains("opengl32.dll") {
            apis.append(.openGL)
        }

        // 3. Detect upscalers (DLSS / Streamline / FSR).
        let hasDLSS = lowerFileNames.contains("nvngx_dlss.dll")
            || lowerFileNames.contains("nvngx_dlssg.dll")
            || lowerFileNames.contains("sl.dlss.dll")
            || lowerFileNames.contains("sl.dlss_g.dll")
            || lowerFileNames.contains("sl.interposer.dll")
        let hasFSR = lowerFileNames.contains("amd_fidelityfx_dx12.dll")
            || lowerFileNames.contains("amd_fidelityfx_vk.dll")
            || lowerFileNames.contains("amd_fidelityfx_upscaler_dx12.dll")
            || lowerFileNames.contains("ffx_fsr2_api_x64.dll")
            || lowerFileNames.contains("ffx_fsr2_api_dx12_x64.dll")

        // 4. Detect kernel anti-cheat signatures on disk.
        let antiCheat = detectAntiCheat(files: lowerFileNames, directories: lowerDirNames)

        // 5. Detect required Windows runtimes (matching 64-bit vs 32-bit PE imports).
        var runtimes: [WindowsRuntime] = []
        let needsVC64 = importedDLLs64.contains("vcruntime140.dll")
            || importedDLLs64.contains("vcruntime140_1.dll")
            || importedDLLs64.contains("msvcp140.dll")
            || engine == .unreal
        let needsVC32 = importedDLLs32.contains("vcruntime140.dll")
            || importedDLLs32.contains("msvcp140.dll")
        if needsVC64 {
            runtimes.append(.vcrun2022)
        }
        if needsVC32 {
            runtimes.append(.vcrun2022x86)
        }

        // 6. Recommend backend and MetalFX.
        let recommendedBackend: GraphicsBackend
        if apis.contains(.dx12) && !apis.contains(.dx11) {
            recommendedBackend = .d3dmetal
        } else if engine == .unreal && apis.contains(.dx12) && hasDLSS {
            recommendedBackend = .d3dmetal
        } else {
            recommendedBackend = .dxmt
        }

        return Analysis(
            engine: engine,
            unrealProjectName: unrealProject,
            graphicsAPIs: apis,
            hasDLSS: hasDLSS,
            hasFSR: hasFSR,
            antiCheat: antiCheat,
            requiredRuntimes: runtimes,
            recommendedBackend: recommendedBackend,
            recommendMetalFX: hasDLSS,
            scannedExecutables: uniqueExes.map(\.lastPathComponent)
        )
    }

    /// Applies safe, non-destructive automatic fixes for an analyzed game inside
    /// `bottle` before launch (currently: suppresses Unreal Engine's bogus
    /// NVIDIA 512.33 driver dialog when MetalFX upscaling is active).
    @discardableResult
    public static func applySafeFixes(
        for analysis: Analysis,
        in bottle: Bottle,
        metalFXActive: Bool? = nil,
        fileManager: FileManager = .default
    ) -> [String] {
        var applied: [String] = []
        let metalFXOn = metalFXActive ?? bottle.config.metalFX
        guard analysis.engine == .unreal,
              let project = analysis.unrealProjectName,
              metalFXOn
        else { return applied }

        let mkss = MKSS(bottle: bottle)
        for userDir in mkss.userDirectories() {
            let configDir = userDir.appendingPathComponent(
                "AppData/Local/\(project)/Saved/Config/Windows", isDirectory: true)
            let fallbackDir = userDir.appendingPathComponent(
                "AppData/Local/\(project)/Saved/Config/WindowsNoEditor", isDirectory: true)
            let targetDir = fileManager.fileExists(atPath: configDir.path)
                ? configDir
                : (fileManager.fileExists(atPath: fallbackDir.path) ? fallbackDir : nil)
            guard let targetDir else { continue }
            let engineIni = targetDir.appendingPathComponent("Engine.ini")
            guard fileManager.fileExists(atPath: engineIni.path),
                  let before = try? IniFile.read(engineIni, fileManager: fileManager)
            else { continue }
            let after = IniFile.setting("r.WarnOfBadDrivers", to: "0", in: "SystemSettings", of: before)
            if after != before, (try? IniFile.write(after, to: engineIni)) != nil {
                applied.append("Disabled bogus Unreal NVIDIA driver warning in \(project)/Engine.ini")
            }
        }
        return applied
    }

    private static func detectAntiCheat(files: Set<String>, directories: Set<String>) -> DetectedAntiCheat? {
        if directories.contains("easyanticheat")
            || files.contains("easyanticheat_eos.exe")
            || files.contains("easyanticheat.sys")
            || files.contains("start_protected_game.exe")
        {
            return DetectedAntiCheat(
                name: "Easy Anti-Cheat",
                note: "Kernel-level anti-cheat detected in game files; online play is usually blocked on macOS."
            )
        }
        if directories.contains("battleye")
            || files.contains("beservice.exe")
            || files.contains("beclient_x64.dll")
            || files.contains("beclient.dll")
        {
            return DetectedAntiCheat(
                name: "BattlEye",
                note: "Kernel-level anti-cheat detected in game files; online servers reject macOS Wine sessions."
            )
        }
        if files.contains("vgk.sys") || files.contains("vgc.exe") {
            return DetectedAntiCheat(
                name: "Riot Vanguard",
                note: "Requires a Windows kernel driver and cannot run on macOS."
            )
        }
        if files.contains("eaanticheat.gameservicelauncher.exe") || files.contains("eaanticheat.installer.exe") {
            return DetectedAntiCheat(
                name: "EA Anticheat",
                note: "Requires a Windows kernel driver and cannot run on macOS."
            )
        }
        if files.contains("gamemon.des") || files.contains("gamemon64.des") {
            return DetectedAntiCheat(
                name: "nProtect GameGuard",
                note: "Kernel-level anti-cheat detected; typically fails to initialize under Wine."
            )
        }
        if files.contains("x3.xem") {
            return DetectedAntiCheat(
                name: "XIGNCODE3",
                note: "Kernel-level anti-cheat detected; typically fails to initialize under Wine."
            )
        }
        return nil
    }

    // MARK: - Minimal PE32 / PE32+ Import Table Parser

    /// Extracts lowercased imported DLL names from a Windows PE executable
    /// without executing it. Returns an empty set if the file is not a valid PE.
    public static func parsePEImports(at url: URL) -> Set<String> {
        parsePEInfo(at: url).imports
    }

    static func parsePEInfo(at url: URL) -> (is64Bit: Bool, imports: Set<String>) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return (true, []) }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 65_536), header.count >= 64 else { return (true, []) }

        // Check DOS header ("MZ") and e_lfanew.
        guard header[0] == 0x4D, header[1] == 0x5A else { return (true, []) }
        let peOffset = Int(readUInt32(header, at: 0x3C))
        guard peOffset >= 0, peOffset + 24 <= header.count else { return (true, []) }
        guard header[peOffset] == 0x50, header[peOffset + 1] == 0x45,
              header[peOffset + 2] == 0x00, header[peOffset + 3] == 0x00
        else { return (true, []) }

        let numSections = Int(readUInt16(header, at: peOffset + 6))
        let optHeaderSize = Int(readUInt16(header, at: peOffset + 20))
        let optOffset = peOffset + 24
        guard optOffset + 2 <= header.count else { return (true, []) }
        let magic = readUInt16(header, at: optOffset)

        // DataDirectory[1] (Import Table): offset 96+8 in PE32 (0x10B), 112+8 in PE32+ (0x20B).
        let is64Bit: Bool
        let importDirOffset: Int
        let numRvaOffset: Int
        switch magic {
        case 0x10B:
            is64Bit = false
            numRvaOffset = optOffset + 92
            importDirOffset = optOffset + 96 + 8
        case 0x20B:
            is64Bit = true
            numRvaOffset = optOffset + 108
            importDirOffset = optOffset + 112 + 8
        default:
            return (true, [])
        }
        guard importDirOffset + 8 <= header.count, numRvaOffset + 4 <= header.count else { return (is64Bit, []) }
        let numRvas = readUInt32(header, at: numRvaOffset)
        guard numRvas >= 2 else { return (is64Bit, []) }

        let importRVA = readUInt32(header, at: importDirOffset)
        let importSize = readUInt32(header, at: importDirOffset + 4)
        guard importRVA > 0, importSize > 0 else { return (is64Bit, []) }

        struct Section {
            let virtualAddress: UInt32
            let virtualSize: UInt32
            let rawOffset: UInt32
            let rawSize: UInt32
        }

        let sectionsOffset = optOffset + optHeaderSize
        var sections: [Section] = []
        for i in 0..<min(numSections, 96) {
            let s = sectionsOffset + i * 40
            guard s + 40 <= header.count else { break }
            sections.append(Section(
                virtualAddress: readUInt32(header, at: s + 12),
                virtualSize: readUInt32(header, at: s + 8),
                rawOffset: readUInt32(header, at: s + 20),
                rawSize: readUInt32(header, at: s + 16)
            ))
        }

        func rvaToOffset(_ rva: UInt32) -> UInt64? {
            for sec in sections {
                let span = max(sec.virtualSize, sec.rawSize)
                if rva >= sec.virtualAddress && rva < sec.virtualAddress &+ span {
                    let delta = rva - sec.virtualAddress
                    guard delta < sec.rawSize else { return nil }
                    return UInt64(sec.rawOffset) + UInt64(delta)
                }
            }
            return nil
        }

        guard let importFileOffset = rvaToOffset(importRVA) else { return (is64Bit, []) }
        let descBytesToRead = min(Int(importSize), 16_384)
        guard (try? handle.seek(toOffset: importFileOffset)) != nil,
              let descData = try? handle.read(upToCount: descBytesToRead)
        else { return (is64Bit, []) }

        var dlls: Set<String> = []
        var cursor = 0
        while cursor + 20 <= descData.count {
            let origFirstThunk = readUInt32(descData, at: cursor)
            let nameRVA = readUInt32(descData, at: cursor + 12)
            let firstThunk = readUInt32(descData, at: cursor + 16)
            if origFirstThunk == 0 && nameRVA == 0 && firstThunk == 0 { break }
            cursor += 20

            guard nameRVA > 0, let nameOff = rvaToOffset(nameRVA) else { continue }
            guard (try? handle.seek(toOffset: nameOff)) != nil,
                  let nameBuf = try? handle.read(upToCount: 128)
            else { continue }
            let end = nameBuf.firstIndex(of: 0) ?? nameBuf.count
            if end > 0, let name = String(bytes: nameBuf[..<end], encoding: .ascii) {
                dlls.insert(name.lowercased())
            }
        }
        return (is64Bit, dlls)
    }

    private static func readUInt16(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}

import Foundation

/// Installs common Windows runtime dependencies (Microsoft Visual C++
/// Redistributable x64/x86) into a bottle so Windows games launch cleanly
/// without missing-DLL crashes.
public enum WindowsRuntime: String, CaseIterable, Codable, Identifiable {
    case vcrun2022 = "vcrun2022"
    case vcrun2022x86 = "vcrun2022_x86"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .vcrun2022: return "Visual C++ 2015-2022 Redistributable (x64)"
        case .vcrun2022x86: return "Visual C++ 2015-2022 Redistributable (x86)"
        }
    }

    var downloadURL: URL {
        switch self {
        case .vcrun2022:
            return URL(string: "https://aka.ms/vs/17/release/vc_redist.x64.exe")!
        case .vcrun2022x86:
            return URL(string: "https://aka.ms/vs/17/release/vc_redist.x86.exe")!
        }
    }
}

public struct RuntimeInstaller {
    public let runner: WineRunner
    public let store: BottleStore

    public init(runner: WineRunner, store: BottleStore = .default()) {
        self.runner = runner
        self.store = store
    }

    public func isInstalled(_ runtime: WindowsRuntime) -> Bool {
        if runner.bottle.config.installedRuntimes.contains(runtime.rawValue) {
            return true
        }
        let path: String
        switch runtime {
        case .vcrun2022: path = "windows/system32/vcruntime140_1.dll"
        case .vcrun2022x86: path = "windows/syswow64/vcruntime140.dll"
        }
        return Self.isMicrosoftDLL(runner.bottle.driveC.appendingPathComponent(path))
    }

    /// Whether `file` is a real Microsoft DLL. Wine puts its own partial
    /// versions under the same names, and marks them right after the DOS header.
    static func isMicrosoftDLL(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 128), head.starts(with: Data("MZ".utf8)) else { return false }
        return head.range(of: Data("Wine builtin DLL".utf8)) == nil
            && head.range(of: Data("Wine placeholder DLL".utf8)) == nil
    }

    @discardableResult
    public func install(_ runtime: WindowsRuntime) throws -> Bool {
        if isInstalled(runtime) { return false }

        let fm = FileManager.default
        let cache = runner.bottle.url.appendingPathComponent("bridge-cache", isDirectory: true)
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        let installer = cache.appendingPathComponent("\(runtime.rawValue).exe")
        if !fm.fileExists(atPath: installer.path) {
            let tmp = cache.appendingPathComponent("\(runtime.rawValue)-\(UUID().uuidString).tmp")
            defer { try? fm.removeItem(at: tmp) }
            try GraphicsInstaller.download(runtime.downloadURL, to: tmp)
            try fm.moveItem(at: tmp, to: installer)
        }
        let log = runner.bottle.logs.appendingPathComponent("runtime-\(runtime.rawValue).log")
        let status = try runner.run([installer.path, "/install", "/quiet", "/norestart"], logFile: log)
        // MSI/VC redistributable success codes: 0 (ok), 1638 (newer already installed), 3010 (reboot pending).
        guard status == 0 || status == 1638 || status == 3010 else {
            throw GraphicsInstaller.InstallError.commandFailed(runtime.rawValue, status)
        }
        try markInstalled(runtime)
        return true
    }

    /// Installs any runtimes declared in `recipe.requiredRuntimes` that are not yet present.
    @discardableResult
    public func ensureRuntimes(for recipe: GameRecipe) throws -> [WindowsRuntime] {
        var installed: [WindowsRuntime] = []
        for id in recipe.requiredRuntimes {
            guard let rt = WindowsRuntime(rawValue: id) else { continue }
            if try install(rt) {
                installed.append(rt)
            }
        }
        return installed
    }

    private func markInstalled(_ runtime: WindowsRuntime) throws {
        var updated = try store.load(runner.bottle.name)
        if !updated.config.installedRuntimes.contains(runtime.rawValue) {
            updated.config.installedRuntimes.append(runtime.rawValue)
            try store.save(updated)
        }
    }
}

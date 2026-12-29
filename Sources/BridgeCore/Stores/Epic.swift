import Foundation

/// Epic Games Store support through `legendary`, an open-source Epic client.
///
/// Epic's own launcher needs Wine patches that upstream Wine does not have, so
/// we skip it: legendary signs in, downloads the Windows build of a game, and
/// starts it with our Wine and bottle.
public struct Epic {
    static let legendaryVersion = "0.21.1"

    /// Folder holding legendary's private Python environment and its login/library data.
    public let toolsRoot: URL
    let fileManager: FileManager

    public enum EpicError: Error, CustomStringConvertible {
        case pythonMissing
        case notInstalled

        public var description: String {
            switch self {
            case .pythonMissing:
                return "Python 3.10 or newer is needed for Epic games. Install it from https://www.python.org/downloads/ and try again."
            case .notInstalled:
                return "legendary is not installed. Run: bridge epic setup"
            }
        }
    }

    public init(toolsRoot: URL, fileManager: FileManager = .default) {
        self.toolsRoot = toolsRoot
        self.fileManager = fileManager
    }

    public static func `default`(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Epic {
        if let override = environment["BRIDGE_TOOLS"], !override.isEmpty {
            return Epic(toolsRoot: URL(fileURLWithPath: override))
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Epic(toolsRoot: support.appendingPathComponent("Bridge/Tools"))
    }

    var venv: URL { toolsRoot.appendingPathComponent("legendary-\(Self.legendaryVersion)", isDirectory: true) }
    var legendary: URL { venv.appendingPathComponent("bin/legendary") }
    /// Kept apart from any other legendary/Heroic install on this Mac.
    var configDirectory: URL { toolsRoot.appendingPathComponent("legendary-config", isDirectory: true) }

    public var isInstalled: Bool { fileManager.isExecutableFile(atPath: legendary.path) }

    /// Installs legendary into its own Python environment. Does nothing if already there.
    public func setup(environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        if isInstalled { return }
        guard let python = Self.find("python3", in: environment["PATH"] ?? "", fileManager: fileManager) else {
            throw EpicError.pythonMissing
        }
        do {
            try GraphicsInstaller.run(python, ["-c", "import sys; sys.exit(sys.version_info < (3, 10))"])
        } catch {
            throw EpicError.pythonMissing
        }
        try fileManager.createDirectory(at: toolsRoot, withIntermediateDirectories: true)
        do {
            try GraphicsInstaller.run(python, ["-m", "venv", venv.path])
            try GraphicsInstaller.run(
                venv.appendingPathComponent("bin/pip").path,
                ["install", "--quiet", "--disable-pip-version-check", "legendary-gl==\(Self.legendaryVersion)"])
        } catch {
            // Leave nothing half-installed behind.
            try? fileManager.removeItem(at: venv)
            throw error
        }
    }

    static func find(_ name: String, in path: String, fileManager: FileManager) -> String? {
        path.split(separator: ":").map { "\($0)/\(name)" }.first { fileManager.isExecutableFile(atPath: $0) }
    }

    /// Where a bottle keeps Epic games: `C:\Games`.
    static func gamesDirectory(in bottle: Bottle) -> URL {
        bottle.driveC.appendingPathComponent("Games", isDirectory: true)
    }

    // MARK: legendary command lines

    static func listArguments() -> [String] {
        ["list", "--platform", "Windows"]
    }

    static func installArguments(app: String, bottle: Bottle) -> [String] {
        ["install", app, "--platform", "Windows", "--base-path", gamesDirectory(in: bottle).path]
    }

    static func launchArguments(app: String, runner: WineRunner) -> [String] {
        ["launch", app, "--wine", runner.engine.wine.path, "--wine-prefix", runner.bottle.url.path]
    }

    // MARK: running legendary

    /// Runs legendary attached to the terminal (it asks questions and shows progress).
    @discardableResult
    func run(_ arguments: [String], environment: [String: String]) throws -> Int32 {
        guard isInstalled else { throw EpicError.notInstalled }
        let process = Process()
        process.executableURL = legendary
        process.arguments = arguments
        var env = environment
        env["LEGENDARY_CONFIG_PATH"] = configDirectory.path
        process.environment = env
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// Opens Epic's sign-in page in the browser and stores the login.
    public func login() throws -> Int32 {
        try run(["auth"], environment: ProcessInfo.processInfo.environment)
    }

    /// Prints the Windows games owned by the signed-in account.
    public func list() throws -> Int32 {
        try run(Self.listArguments(), environment: ProcessInfo.processInfo.environment)
    }

    /// Downloads a game's Windows build into the bottle.
    public func install(app: String, bottle: Bottle) throws -> Int32 {
        try fileManager.createDirectory(at: Self.gamesDirectory(in: bottle), withIntermediateDirectories: true)
        return try run(
            Self.installArguments(app: app, bottle: bottle), environment: ProcessInfo.processInfo.environment)
    }

    /// Starts an installed game in the bottle, with the bottle's graphics settings.
    public func launch(app: String, runner: WineRunner) throws -> Int32 {
        try run(Self.launchArguments(app: app, runner: runner), environment: runner.environment())
    }
}

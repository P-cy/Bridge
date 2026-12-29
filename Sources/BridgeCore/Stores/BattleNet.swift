import Foundation

/// Starts Blizzard's Battle.net client inside a bottle.
///
/// Blizzard games are installed, updated and started by this client, so it is
/// the launcher for everything played there.
public struct BattleNet {
    static let windowsPath = #"C:\Program Files (x86)\Battle.net\Battle.net.exe"#

    /// Battle.net draws its pages with a built-in Chromium. Under Wine its
    /// separate graphics process cannot draw and the sign-in page stays blank,
    /// so these make it draw on the CPU inside the main process. The same
    /// options Recall's launcher passes.
    static let rendererArguments = [
        "--disable-gpu-compositing", "--from-launcher", "--in-process-gpu",
        "--use-gl=angle", "--use-angle=swiftshader",
    ]

    /// Battle.net's own product code for Overwatch.
    public static let overwatch = "Pro"

    public let runner: WineRunner

    public enum BattleNetError: Error, CustomStringConvertible {
        case notInstalled(String)

        public var description: String {
            switch self {
            case .notInstalled(let bottle):
                return "Battle.net is not installed in bottle '\(bottle)'. Run Blizzard's installer in it first."
            }
        }
    }

    public init(runner: WineRunner) {
        self.runner = runner
    }

    /// Whether Battle.net.exe exists in the bottle. Needs no engine.
    public static func isInstalled(in bottle: Bottle) -> Bool {
        FileManager.default.fileExists(
            atPath: bottle.driveC.appendingPathComponent("Program Files (x86)/Battle.net/Battle.net.exe").path)
    }

    public var isInstalled: Bool { Self.isInstalled(in: runner.bottle) }

    /// The command line that opens Battle.net. With `game`, Battle.net also
    /// starts that game; a Battle.net that is already open receives the
    /// request and this second copy exits.
    static func arguments(game: String? = nil) -> [String] {
        [windowsPath] + rendererArguments + (game.map { ["--exec=launch \($0)"] } ?? [])
    }

    /// Battle.net's installer offers to start it with Windows. Wine honours
    /// that whenever it refreshes a bottle, which would open a Battle.net
    /// without the renderer options behind our back, so the entry is removed.
    func removeAutostart() throws {
        try runner.run(
            ["reg", "delete", #"HKCU\Software\Microsoft\Windows\CurrentVersion\Run"#, "/v", "Battle.net", "/f"],
            logFile: runner.bottle.logs.appendingPathComponent("battlenet-autostart.log"))
    }

    /// Opens Battle.net and waits until the process started here exits.
    @discardableResult
    public func launch(game: String? = nil) throws -> Int32 {
        guard isInstalled else { throw BattleNetError.notInstalled(runner.bottle.name) }
        try removeAutostart()
        return try runner.run(
            Self.arguments(game: game), logFile: runner.bottle.logs.appendingPathComponent("battlenet.log"))
    }
}

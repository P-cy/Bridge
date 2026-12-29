import Foundation

/// Remembers a game that closed right after it started.
///
/// Bridge.app quits once the game is running, so it cannot show a message when
/// the game crashes a few seconds later. The helper leaves a note in the bottle
/// and the app shows it the next time it opens.
public struct QuickExit {
    /// A game that ran for less than this probably crashed.
    static let threshold: TimeInterval = 45

    private let file: URL

    public init(bottle: Bottle) {
        file = bottle.url.appendingPathComponent(".quick-exit")
    }

    /// Records the run of `game`, or clears the note when it ran long enough.
    public func record(game: String, ranFor duration: TimeInterval) {
        clear()
        guard duration < Self.threshold else { return }
        try? game.write(to: file, atomically: true, encoding: .utf8)
    }

    public func clear() {
        try? FileManager.default.removeItem(at: file)
    }

    /// The game that closed early, if any. Each note is returned once.
    public func take() -> String? {
        guard let game = try? String(contentsOf: file, encoding: .utf8), !game.isEmpty else { return nil }
        clear()
        return game
    }
}

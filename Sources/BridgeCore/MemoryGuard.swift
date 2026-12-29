import Foundation

/// Decides when a running game has filled so much of the Mac's memory that the
/// player should save and start it again.
///
/// Some games keep growing for as long as they run. On a Mac with 16 GB that
/// ends in stutter and, now and then, a freeze that loses unsaved progress.
public struct MemoryGuard {
    /// Three quarters of the Mac's memory: above that macOS starts to swap hard.
    let limit: UInt64
    /// A game that is simply large from the start is left alone.
    static let minimumGrowth: UInt64 = 1536 << 20
    /// How much further it must grow before the player is told again.
    static let repeatStep: UInt64 = 2 << 30
    /// Loading a world is not growth, so counting starts after this.
    static let settleTime: TimeInterval = 180

    private var baseline: UInt64?
    private var lastWarning: UInt64?

    public init(physicalMemory: UInt64 = SystemProbe.physicalMemory()) {
        limit = physicalMemory / 4 * 3
    }

    public mutating func shouldWarn(footprint: UInt64, playedFor seconds: TimeInterval) -> Bool {
        guard footprint > 0, seconds >= Self.settleTime else { return false }
        let start = baseline ?? footprint
        baseline = min(start, footprint)
        guard footprint >= limit, footprint >= start + Self.minimumGrowth else { return false }
        if let lastWarning, footprint < lastWarning + Self.repeatStep { return false }
        lastWarning = footprint
        return true
    }
}

import CoreGraphics
import Foundation

/// Temporary macOS session optimizations for cooler, smoother gaming on fanless
/// Apple Silicon MacBooks, automatically reverted when the game session ends.
///
/// Two verified zero-visual-loss wins:
/// 1. **Native 1:2 Retina display mode** (e.g. `1440x932` @ `2880x1864` on a 15"
///    MacBook Air instead of virtual scaled `1710x1107` @ `3420x2214`).
///    - Cuts output pixels ~29% and eliminates WindowServer non-integer
///      resampling overhead (often 30-40% CPU).
///    - Uses `kCGConfigureForAppOnly`, so macOS WindowServer itself reverts the
///      display back to the user's normal scaling even if Bridge exits abruptly.
/// 2. **Pause Stage Manager** (`com.apple.WindowManager GloballyEnabled`) while
///    playing so WindowServer stops compositing off-screen window strips,
///    allowing `WINEMAC_DIRECT_SCANOUT=1` and macOS Game Mode to engage cleanly
///    and preventing mouse edge bounce-out. Restored on exit (and on SIGINT/SIGTERM).
public final class CoolSession {
    public struct Options: Equatable {
        public var nativeRetinaDisplay: Bool
        public var pauseStageManager: Bool

        public init(nativeRetinaDisplay: Bool = true, pauseStageManager: Bool = true) {
            self.nativeRetinaDisplay = nativeRetinaDisplay
            self.pauseStageManager = pauseStageManager
        }
    }

    public struct ActiveChange: Equatable {
        public let summary: String
    }

    /// `kDisplayModeDefaultFlag` in IOKit / CoreGraphics display mode flags.
    static let defaultModeFlag: UInt32 = 0x0200_0000

    private let options: Options
    private let lock = NSLock()
    private var active = false
    private var originalDisplayID: CGDirectDisplayID?
    private var originalDisplayMode: CGDisplayMode?
    private var pausedStageManager = false
    private var signalSources: [DispatchSourceSignal] = []

    public init(options: Options = Options()) {
        self.options = options
    }

    /// Pure decision rule: switch only when the current display uses a virtual
    /// scaled Retina backing larger than the native 1:2 Retina mode (e.g.
    /// `3420x2214` virtual on a `2880x1864` physical panel).
    public static func shouldSwitchToNativeRetina(
        currentLogicalWidth: Int,
        currentPixelWidth: Int,
        nativeLogicalWidth: Int,
        nativePixelWidth: Int
    ) -> Bool {
        guard nativeLogicalWidth > 0, nativePixelWidth > 0 else { return false }
        guard currentLogicalWidth != nativeLogicalWidth || currentPixelWidth != nativePixelWidth else {
            return false
        }
        return currentPixelWidth > nativePixelWidth
    }

    /// Finds the built-in display's native 1:2 HiDPI mode (e.g. 1440x932 @ 2880x1864).
    public static func nativeRetinaMode(for displayID: CGDirectDisplayID = CGMainDisplayID()) -> CGDisplayMode? {
        let opts: CFDictionary = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        guard let modes = CGDisplayCopyAllDisplayModes(displayID, opts) as? [CGDisplayMode] else {
            return nil
        }
        let currentRefresh = CGDisplayCopyDisplayMode(displayID)?.refreshRate ?? 60.0
        let candidates = modes.filter { mode in
            (mode.ioFlags & defaultModeFlag) != 0
                && mode.pixelWidth == mode.width * 2
                && mode.pixelHeight == mode.height * 2
        }
        if let exact = candidates.first(where: { abs($0.refreshRate - currentRefresh) < 1.0 }) {
            return exact
        }
        return candidates.first
    }

    /// Returns the main display's native 1:2 Retina logical dimensions, if available.
    public static func nativeRetinaLogicalSize(for displayID: CGDirectDisplayID = CGMainDisplayID()) -> (width: Int, height: Int)? {
        guard let mode = nativeRetinaMode(for: displayID) else { return nil }
        return (mode.width, mode.height)
    }

    /// Reads whether macOS Stage Manager is currently enabled.
    public static func isStageManagerEnabled() -> Bool {
        CFPreferencesAppSynchronize("com.apple.WindowManager" as CFString)
        guard let raw = CFPreferencesCopyAppValue(
            "GloballyEnabled" as CFString, "com.apple.WindowManager" as CFString)
        else { return false }
        if let num = raw as? NSNumber { return num.boolValue }
        return false
    }

    /// Sets macOS Stage Manager enabled state via `defaults write` so WindowManager observes it live.
    @discardableResult
    private static func setStageManagerEnabled(_ enabled: Bool) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = [
            "write", "com.apple.WindowManager", "GloballyEnabled", "-bool", enabled ? "true" : "false",
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        CFPreferencesAppSynchronize("com.apple.WindowManager" as CFString)
        return process.terminationStatus == 0
    }

    /// Activates the cool gaming session and returns human-readable descriptions of applied changes.
    @discardableResult
    public func begin() -> [ActiveChange] {
        lock.lock()
        defer { lock.unlock() }
        guard !active else { return [] }
        active = true
        var changes: [ActiveChange] = []

        if options.nativeRetinaDisplay {
            let displayID = CGMainDisplayID()
            if let current = CGDisplayCopyDisplayMode(displayID),
               let native = Self.nativeRetinaMode(for: displayID),
               Self.shouldSwitchToNativeRetina(
                   currentLogicalWidth: current.width,
                   currentPixelWidth: current.pixelWidth,
                   nativeLogicalWidth: native.width,
                   nativePixelWidth: native.pixelWidth
               )
            {
                var config: CGDisplayConfigRef?
                if CGBeginDisplayConfiguration(&config) == .success, let config {
                    let configured = CGConfigureDisplayWithDisplayMode(config, displayID, native, nil)
                    if configured == .success,
                       CGCompleteDisplayConfiguration(config, .forAppOnly) == .success
                    {
                        originalDisplayID = displayID
                        originalDisplayMode = current
                        changes.append(ActiveChange(
                            summary: "Display \(current.width)x\(current.height) -> \(native.width)x\(native.height) native 1:2 Retina (auto-restores on exit)"
                        ))
                    } else {
                        CGCancelDisplayConfiguration(config)
                    }
                }
            }
        }

        if options.pauseStageManager, Self.isStageManagerEnabled() {
            if Self.setStageManagerEnabled(false) {
                pausedStageManager = true
                changes.append(ActiveChange(
                    summary: "Stage Manager paused for Direct Scanout & mouse lock (auto-restores on exit)"
                ))
            }
        }

        if !changes.isEmpty {
            installSignalCleanup()
        }
        return changes
    }

    /// Restores any display or Stage Manager changes made by `begin()`. Safe to call multiple times.
    public func end() {
        lock.lock()
        let wasActive = active
        let displayID = originalDisplayID
        let originalMode = originalDisplayMode
        let shouldRestoreStageManager = pausedStageManager
        let sources = signalSources
        active = false
        originalDisplayID = nil
        originalDisplayMode = nil
        pausedStageManager = false
        signalSources = []
        lock.unlock()

        for src in sources { src.cancel() }
        guard wasActive else { return }

        if let displayID, let originalMode {
            var config: CGDisplayConfigRef?
            if CGBeginDisplayConfiguration(&config) == .success, let config {
                if CGConfigureDisplayWithDisplayMode(config, displayID, originalMode, nil) == .success {
                    _ = CGCompleteDisplayConfiguration(config, .forAppOnly)
                } else {
                    CGCancelDisplayConfiguration(config)
                }
            }
        }

        if shouldRestoreStageManager {
            _ = Self.setStageManagerEnabled(true)
        }
    }

    private func installSignalCleanup() {
        let signals: [Int32] = [SIGINT, SIGTERM]
        for sig in signals {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .global(qos: .userInitiated))
            src.setEventHandler { [weak self] in
                self?.end()
                signal(sig, SIG_DFL)
                raise(sig)
            }
            src.resume()
            signalSources.append(src)
        }
    }

    deinit {
        end()
    }
}

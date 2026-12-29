import AppKit
import BridgeCLI
import BridgeCore
import SwiftUI

@main
enum Main {
    static func main() {
        if (CommandLine.arguments[0] as NSString).lastPathComponent == "bridge" {
            BridgeCLI.main()
        } else {
            BridgeApp.main()
        }
    }
}

struct BridgeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        // Finder brings Bridge.app forward by itself; a bare `swift run` does not.
        if Bundle.main.bundleIdentifier == nil {
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }

    var body: some Scene {
        Window("Bridge", id: "main") {
            HomeView()
                .environmentObject(model)
                .frame(minWidth: 760, minHeight: 500)
                .preferredColorScheme(.dark)
                .onAppear {
                    model.reload()
                    model.checkForQuickExit()
                    model.restoreHotCornersIfLeftPaused()
                }
        }
        .defaultSize(width: 1000, height: 640)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .toolbar) {
                Button(L10n.refresh) {
                    model.reload()
                }
                .keyboardShortcut("r", modifiers: .command)
                Button(L10n.addGame) {
                    model.addCustomGame()
                }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(model.bottle == nil)
            }
        }
    }
}

/// Asks before quitting in the middle of setup, which would leave it half done.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var isSettingUp = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Self.isSettingUp else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = L10n.quitDuringSetupTitle
        alert.informativeText = L10n.quitDuringSetupBody
        alert.addButton(withTitle: L10n.keepWaiting)
        alert.addButton(withTitle: L10n.quitAnyway)
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}

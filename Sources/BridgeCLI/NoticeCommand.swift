import AppKit
import ArgumentParser

/// Shows a short message above a full-screen game, then goes away. It takes no
/// clicks or keys, so it cannot pull the player out of the game, and it needs
/// no notification permission.
struct NoticeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "notice", abstract: "Show a short message above the game.", shouldDisplay: false)
    @Argument var game: String
    @Argument var gigabytes: Int
    @Option var seconds: Double = 12

    static func text(game: String, gigabytes: Int, thai: Bool) -> (title: String, body: String) {
        thai
            ? ("\(game) ใช้แรมไป \(gigabytes) GB แล้ว", "เซฟแล้วเปิดเกมใหม่เมื่อสะดวก เกมจะกลับมาลื่น")
            : ("\(game) is using \(gigabytes) GB of memory", "Save and restart the game when you can. It will run smoothly again.")
    }

    static var isThai: Bool {
        switch UserDefaults.standard.string(forKey: "bridge.app.language") {
        case "th": return true
        case "en": return false
        default: return Locale.preferredLanguages.first?.hasPrefix("th") == true
        }
    }

    func run() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let text = Self.text(game: game, gigabytes: gigabytes, thai: Self.isThai)

        let title = NSTextField(labelWithString: text.title)
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = .white
        let body = NSTextField(labelWithString: text.body)
        body.font = .systemFont(ofSize: 13)
        body.textColor = NSColor.white.withAlphaComponent(0.8)
        let stack = NSStackView(views: [title, body])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 18, bottom: 14, right: 18)
        stack.wantsLayer = true
        stack.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.92).cgColor
        stack.layer?.cornerRadius = 12

        // A leading stack view does not reserve its right inset by itself.
        let size = NSSize(
            width: max(title.fittingSize.width, body.fittingSize.width) + 36, height: stack.fittingSize.height)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = stack
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .screenSaver
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        if let screen = NSScreen.main {
            panel.setFrameOrigin(NSPoint(
                x: screen.frame.midX - size.width / 2,
                y: screen.frame.maxY - size.height - 48))
        }
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { app.terminate(nil) }
        app.run()
    }
}

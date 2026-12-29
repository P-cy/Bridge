import BridgeCore
import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case auto
    case en
    case th

    var id: String { rawValue }

    static let defaultsKey = "bridge.app.language"

    static func load() -> AppLanguage {
        if let raw = UserDefaults.standard.string(forKey: defaultsKey),
           let parsed = AppLanguage(rawValue: raw)
        {
            return parsed
        }
        return .auto
    }

    func save() {
        UserDefaults.standard.set(rawValue, forKey: Self.defaultsKey)
    }
}

/// Plain bilingual strings (English default, Thai when macOS is set to Thai or chosen in Options).
enum L10n {
    static var override: AppLanguage = AppLanguage.load()

    static var isThai: Bool {
        switch override {
        case .en: return false
        case .th: return true
        case .auto: return Locale.preferredLanguages.first?.hasPrefix("th") == true
        }
    }

    static func t(_ en: String, _ th: String) -> String {
        isThai ? th : en
    }

    // Toolbar & Navigation
    static var addGame: String { t("Add Game", "เพิ่มเกม") }
    static var copyReport: String { t("Copy Report", "คัดลอกรายงาน") }
    static var copiedReportToast: String { t("Report copied. Paste it into an issue on GitHub.", "คัดลอกแล้ว นำไปวางในหน้าแจ้งปัญหาบน GitHub") }
    static var settings: String { t("Options", "ตัวเลือก") }
    static var saveFolderHelp: String { t("Open game save folder", "เปิดโฟลเดอร์เซฟเกม") }
    static var refresh: String { t("Refresh", "รีเฟรช") }
    static var searchGames: String { t("Search games", "ค้นหาเกม") }

    // Settings / Rescue Popover
    static var language: String { t("Language", "ภาษา") }
    static var languageAuto: String { t("Auto", "อัตโนมัติ") }
    static var forceQuitGames: String { t("Force Quit Stuck Game", "บังคับปิดเกมที่ค้าง") }
    static var forceQuitConfirmTitle: String { t("Force quit everything?", "บังคับปิดทั้งหมดเลยไหม?") }
    static var forceQuitConfirmBody: String {
        t(
            "This stops the game and Steam at once. Progress you have not saved and running downloads are interrupted.",
            "เกมและ Steam จะถูกปิดทันที ความคืบหน้าที่ยังไม่เซฟจะหาย และเกมที่กำลังโหลดอยู่จะหยุดกลางคัน"
        )
    }
    static var forceQuitFailed: String {
        t(
            "Something is still running. Wait a few seconds and try again, or restart your Mac.",
            "ยังมีโปรแกรมที่ปิดไม่ลง รอสักครู่แล้วลองใหม่ หรือรีสตาร์ตเครื่อง"
        )
    }
    static var quitDuringSetupTitle: String { t("Setup is still running", "ยังติดตั้งไม่เสร็จ") }
    static var quitDuringSetupBody: String {
        t(
            "If you quit now, setup stops and has to be started again.",
            "ถ้าออกตอนนี้ การติดตั้งจะหยุดและต้องเริ่มใหม่"
        )
    }
    static var keepWaiting: String { t("Keep Waiting", "รอต่อ") }
    static var quitAnyway: String { t("Quit Anyway", "ออกเลย") }
    static var forceQuitDoneToast: String { t("Stopped background games", "ปิดเกมที่ค้างเรียบร้อย") }
    static var openLogsFolder: String { t("Open Logs Folder", "เปิดโฟลเดอร์ Log") }

    // Steam
    static var openSteam: String { t("Open Steam", "เปิด Steam") }
    static var closeSteam: String { t("Close Steam", "ปิด Steam") }
    static var closingSteam: String { t("Closing Steam…", "กำลังปิด Steam…") }
    static var setupSteam: String { t("Set Up Steam", "ติดตั้ง Steam") }

    // Detail Pane
    static var play: String { t("Play", "เล่น") }
    static var revealInFinder: String { t("Show in Finder", "เปิดโฟลเดอร์") }
    static var removeFromLibrary: String { t("Remove", "นำออก") }
    static var chooseExecutablePrompt: String { t("Choose a Windows game (.exe)", "เลือกไฟล์เกม Windows (.exe)") }
    static var missingExecutable: String { t("Game file not found at this path.", "หาไฟล์เกมไม่เจอ อาจถูกย้ายหรือลบไปแล้ว") }

    // Picture panel
    static var picture: String { t("Picture", "ปรับภาพ") }
    static var close: String { t("Close", "ปิด") }
    static var fineTune: String { t("Fine-tune", "ปรับทีละอย่าง") }
    static var changeInsideGame: String {
        t("Change this game's graphics in its own menu.", "เกมนี้ปรับกราฟิกในเมนูของเกม")
    }
    static var smoother: String { t("Smoother", "ช่วยให้ลื่นขึ้น") }
    static var smootherNote: String {
        t("Turn on DLSS in the game's own settings too.", "เปิด DLSS ในหน้าตั้งค่าของเกมด้วย")
    }
    static var noTearing: String { t("No screen tearing", "กันภาพฉีก") }
    static var keepMouseInGame: String { t("Ignore screen corners", "กันเมาส์ชนมุมจอ") }
    static var keepMouseInGameNote: String {
        t("Your Mac's hot corners rest while you play.", "พักคำสั่งมุมจอของ Mac ไว้ระหว่างเล่น")
    }

    static func level(_ level: Int) -> String {
        switch level {
        case ..<1: return t("Low", "ต่ำ")
        case 1: return t("Medium", "กลาง")
        case 2: return t("High", "สูง")
        case 3: return t("Max", "สุด")
        default: return t("Beyond max", "เกินสุด")
        }
    }

    static func option(_ option: UnrealSettings.Option) -> String {
        switch option {
        case .textures: return t("Textures", "พื้นผิว")
        case .shadows: return t("Shadows", "เงา")
        case .effects: return t("Effects", "เอฟเฟกต์")
        case .viewDistance: return t("View distance", "ระยะมองเห็น")
        case .foliage: return t("Grass and trees", "หญ้าและต้นไม้")
        case .postProcessing: return t("Finishing effects", "เบลอและแสงฟุ้ง")
        case .antiAliasing: return t("Edge smoothing", "ลบรอยหยัก")
        case .lighting: return t("Lighting", "แสง")
        case .reflections: return t("Reflections", "เงาสะท้อน")
        case .shading: return t("Surface detail", "รายละเอียดวัสดุ")
        }
    }

    static var addFromSteam: String { t("Get One from Steam", "โหลดจาก Steam") }
    static var addFromFile: String { t("Choose an .exe File…", "เลือกไฟล์ .exe…") }

    // Controls
    static var graphics: String { t("Graphics", "กราฟิก") }
    static var presetsNeedFirstLaunch: String {
        t(
            "Start the game once, then change its graphics here.",
            "เปิดเกมหนึ่งครั้งก่อน แล้วค่อยกลับมาปรับตรงนี้"
        )
    }
    static var vsync: String { t("VSync", "VSync") }
    static var showFPS: String { t("Show frame rate", "โชว์ตัวเลขเฟรม") }

    // Anti-Cheat Warnings & Confirmation
    static var antiCheatConfirmTitle: String {
        t("Launch blocked game anyway?", "ต้องการลองเปิดเกมนี้หรือไม่?")
    }
    static var antiCheatConfirmBody: String {
        t(
            "This game uses kernel-level anti-cheat that does not work on macOS and will likely close or refuse to connect.",
            "เกมนี้ใช้ระบบกันโกงระดับเคอร์เนลซึ่งไม่รองรับบน macOS และมักจะเด้งออกหรือเชื่อมต่อไม่ได้"
        )
    }
    static var launchAnyway: String { t("Launch Anyway", "ลองเปิดต่อ") }
    static var cancel: String { t("Cancel", "ยกเลิก") }

    static func antiCheatDetail(_ entry: AntiCheatEntry) -> String {
        if isThai {
            return entry.blocksMacOS
                ? "เกมนี้ใช้ \(entry.antiCheat) ซึ่งไม่รองรับบน macOS จึงเล่นออนไลน์ไม่ได้"
                : "เล่นคนเดียวหรือออฟไลน์ได้ แต่โหมดออนไลน์ใช้ \(entry.antiCheat) ซึ่งไม่รองรับบน macOS"
        }
        return "\(entry.antiCheat): \(entry.note)"
    }

    // Empty / First-Run Setup States
    static var emptySteamTitle: String { t("Play Windows games on your Mac", "เล่นเกม Windows บน Mac") }
    static var emptySteamSubtitle: String {
        t(
            "Setup downloads about 350 MB and installs Steam for you. It takes a few minutes, depending on your internet.",
            "การติดตั้งจะโหลดไฟล์ประมาณ 350 MB และลง Steam ให้ ใช้เวลาไม่กี่นาทีแล้วแต่ความเร็วเน็ต"
        )
    }
    /// Shown above the button that downloads D3DMetal.
    static var downloadNotice: String {
        // Before macOS 26, setup uses DXMT and downloads nothing from Apple.
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 else {
            return t(
                "This downloads Valve's Steam to your Mac. By continuing you agree to [Valve's](https://store.steampowered.com/subscriber_agreement/) license terms.",
                "ขั้นตอนนี้จะโหลด Steam ของ Valve ลงเครื่อง การกดต่อถือว่ายอมรับเงื่อนไขของ [Valve](https://store.steampowered.com/subscriber_agreement/)"
            )
        }
        return t(
            "This downloads Apple's Game Porting Toolkit (repackaged by Gcenx) and Valve's Steam to your Mac. By continuing you agree to [Apple's](https://developer.apple.com/games/game-porting-toolkit/) and [Valve's](https://store.steampowered.com/subscriber_agreement/) license terms.",
            "ขั้นตอนนี้จะโหลด Game Porting Toolkit ของ Apple (ชุดที่ Gcenx จัดแพ็กเกจ) และ Steam ของ Valve ลงเครื่อง การกดต่อถือว่ายอมรับเงื่อนไขของ [Apple](https://developer.apple.com/games/game-porting-toolkit/) และ [Valve](https://store.steampowered.com/subscriber_agreement/)"
        )
    }
    static var rosettaNeeded: String {
        t(
            "Rosetta 2 is required to run Windows games on Apple Silicon.",
            "ต้องติดตั้ง Rosetta 2 ก่อนเพื่อรันเกม Windows บน Apple Silicon"
        )
    }
    static var installRosetta: String { t("Install Rosetta 2", "ติดตั้ง Rosetta 2") }
    static var installingRosetta: String { t("Installing Rosetta 2…", "กำลังติดตั้ง Rosetta 2…") }
    static var emptyLibraryTitle: String { t("No games installed yet", "ยังไม่มีเกมในเครื่อง") }
    static var emptyLibrarySubtitle: String {
        t(
            "Open Steam to download games from your account. Installed games appear here automatically.",
            "เปิด Steam เพื่อโหลดเกมจากบัญชีของคุณ เกมที่ติดตั้งแล้วจะโผล่ในหน้านี้โดยอัตโนมัติ"
        )
    }

    // Friendly Progress & Error Messages
    static var applyingSettings: String { t("Updating settings…", "กำลังปรับค่า…") }
    static var settingUpSteam: String { t("Setting up Steam…", "กำลังติดตั้ง Steam…") }

    static func launchingGame(_ name: String) -> String {
        t("Launching \(name)… Bridge closes itself once the game is running.", "กำลังเปิด \(name)… พอเกมขึ้นแล้ว Bridge จะปิดตัวเอง")
    }

    static func stillLaunching(_ name: String) -> String {
        t(
            "Still starting \(name). The first start can take several minutes. If Steam asks you to sign in, do it in its window. If the game has an update, Steam downloads it first.",
            "กำลังเปิด \(name) อยู่ ครั้งแรกอาจใช้เวลาหลายนาที ถ้า Steam ขอให้ล็อกอิน ให้ล็อกอินในหน้าต่างของ Steam ถ้าเกมมีอัปเดต Steam ต้องโหลดให้เสร็จก่อน"
        )
    }

    static var openingSteamFirstTime: String {
        t(
            "The first time, Steam updates itself (~256 MB). Then sign in and download a game in the Steam window. When the download is done, click Close Steam to play.",
            "ครั้งแรก Steam จะอัปเดตตัวเองก่อน (~256 MB) จากนั้นล็อกอินและโหลดเกมในหน้าต่าง Steam โหลดเสร็จแล้วกด ปิด Steam เพื่อกลับมากดเล่น"
        )
    }
    static var steamRunningStatus: String {
        t(
            "Steam is open. When your downloads finish, click Close Steam to play.",
            "Steam เปิดอยู่ โหลดเกมเสร็จแล้วต้องกด ปิด Steam ก่อน ถึงจะกดเล่นได้"
        )
    }
    static var steamSetupDoneToast: String {
        t("Steam is ready. Click Open Steam to sign in.", "ติดตั้ง Steam เสร็จแล้ว กด เปิด Steam เพื่อล็อกอินได้เลย")
    }
    static var unpacking: String { t("Download finished. Unpacking…", "โหลดเสร็จแล้ว กำลังแตกไฟล์…") }
    static var alertTitle: String { t("Something Went Wrong", "เกิดปัญหา") }
    static var ok: String { t("OK", "ตกลง") }
    static var missingCLI: String {
        t(
            "The Bridge helper was not found inside the app. Reinstall Bridge and try again.",
            "ไม่พบตัวรันเกมในแอป กรุณาติดตั้งแอปใหม่อีกครั้ง"
        )
    }
    static var launchSettingsFirst: String {
        t(
            "Start the game once, then change its graphics here.",
            "เปิดเกมหนึ่งครั้งก่อน แล้วค่อยกลับมาปรับตรงนี้"
        )
    }
    static var quitGameBeforeEditing: String {
        t(
            "Quit the game before changing its graphics settings.",
            "กรุณาปิดเกมก่อนปรับตั้งค่ากราฟิก"
        )
    }
    static var missingEngineBeforeLaunch: String {
        t(
            "The files that run Windows games are missing. Click Repair to download them again. Your games are not affected.",
            "ไฟล์ที่ใช้รันเกม Windows หายไป กด ซ่อม เพื่อโหลดใหม่ เกมที่ลงไว้จะไม่หาย"
        )
    }
    static var stopSteamBeforeSwitching: String {
        t(
            "Close Steam and any running game before switching graphics mode.",
            "กรุณาปิด Steam และเกมที่เปิดอยู่ก่อนสลับโหมดกราฟิก"
        )
    }
    static var steamStillClosing: String {
        t(
            "Steam has not closed yet. It may be finishing a download or saving to the cloud. Try again in a minute.",
            "Steam ยังปิดไม่เสร็จ อาจกำลังโหลดเกมหรือซิงก์เซฟอยู่ ลองใหม่อีกครั้งในหนึ่งนาที"
        )
    }
    static func diskFull(_ gb: Int) -> String {
        t(
            "Not enough free disk space. Setup needs about \(gb) GB.",
            "พื้นที่ในเครื่องไม่พอ การติดตั้งต้องใช้ประมาณ \(gb) GB"
        )
    }
    static var utf16Settings: String {
        t(
            "This game's settings file uses a format Bridge cannot edit safely. Nothing was changed.",
            "ไฟล์ตั้งค่าของเกมนี้ใช้รูปแบบที่ Bridge แก้ไม่ได้อย่างปลอดภัย จึงไม่ได้เปลี่ยนอะไร"
        )
    }
    static var repairEngine: String { t("Repair", "ซ่อม") }
    static var details: String { t("Details:", "รายละเอียด:") }
    static var networkError: String {
        t(
            "Download failed. Check your internet connection and try again.",
            "ดาวน์โหลดไม่สำเร็จ ตรวจสอบการเชื่อมต่ออินเทอร์เน็ตแล้วลองใหม่อีกครั้ง"
        )
    }
    static var checksumError: String {
        t(
            "The downloaded runtime failed verification. Check your connection and try again.",
            "ไฟล์ที่ดาวน์โหลดไม่ผ่านการตรวจสอบความถูกต้อง กรุณาลองใหม่อีกครั้ง"
        )
    }
    static func closedQuickly(_ game: String) -> String {
        t(
            "\(game) closed soon after it started. It may not work on this Mac yet. If you closed it yourself, ignore this. Otherwise click Copy Report and paste it into an issue on GitHub.",
            "\(game) ปิดไปหลังเปิดได้ไม่นาน อาจยังเล่นบนเครื่องนี้ไม่ได้ ถ้าปิดเองก็ไม่ต้องสนใจข้อความนี้ ถ้าไม่ใช่ ให้กด คัดลอกรายงาน แล้วเอาไปวางใน Issue บน GitHub"
        )
    }
    /// Shown for large games on Macs with less than 16 GB.
    static func lowMemory(_ gb: Int) -> String {
        t(
            "This Mac has \(gb) GB of memory. Large games may stutter. Closing other apps helps.",
            "เครื่องนี้มีแรม \(gb) GB เกมใหญ่ๆ อาจกระตุก ปิดแอปอื่นก่อนเล่นจะช่วยได้"
        )
    }
    static var reportProblem: String { t("Report a Problem on GitHub", "แจ้งปัญหาบน GitHub") }
    static var rosettaFailed: String {
        t(
            "Rosetta 2 could not be installed. Check your internet connection and try again.",
            "ติดตั้ง Rosetta 2 ไม่สำเร็จ ตรวจสอบอินเทอร์เน็ตแล้วลองใหม่"
        )
    }
    static var steamFailed: String {
        t(
            "Steam closed unexpectedly. Try opening it again. If that does not help, click Copy Report.",
            "Steam ปิดตัวผิดปกติ ลองเปิดใหม่อีกครั้ง ถ้ายังไม่ได้ให้กด คัดลอกรายงาน"
        )
    }
    static var unexpectedError: String {
        t(
            "Something went wrong. Check your free disk space and internet connection, then try again.",
            "ทำไม่สำเร็จ ตรวจสอบพื้นที่ว่างและอินเทอร์เน็ตแล้วลองใหม่"
        )
    }
    static func withDetails(_ message: String, _ raw: String) -> String {
        "\(message)\n\n\(details)\n\(raw)"
    }
    static var useRecommended: String { t("Use Recommended Settings", "ใช้ค่าแนะนำ") }
    static var launchFailedFallback: String {
        t(
            "The game failed to start. Click Copy Report or Open Logs Folder to inspect what happened.",
            "เปิดเกมไม่สำเร็จ กด คัดลอกรายงาน หรือเปิดโฟลเดอร์ Log เพื่อดูสาเหตุ"
        )
    }
}

import Foundation

/// What a game's memory is made of: graphics, the game's own heap, and so on.
/// Read with macOS's own `footprint` tool, which takes about 0.2 seconds and
/// does not stop the game.
enum MemoryBreakdown {
    static let tool = "/usr/bin/footprint"
    /// Smaller parts are noise next to a game of several gigabytes.
    static let smallestPart = 64.0
    /// About ten long sessions.
    static let largestLog = 1 << 20

    static func shouldStartAgain(log: URL) -> Bool {
        let size = try? FileManager.default.attributesOfItem(atPath: log.path)[.size] as? Int
        return (size ?? .max) > largestLog
    }

    /// `" | IOAccelerator (graphics) 3775, WINE_RESERVE 2848"`, or nothing when
    /// it cannot be read.
    static func summary(pid: pid_t) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["-p", "\(pid)"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let parts = parse(String(decoding: output, as: UTF8.self))
        return parts.isEmpty ? "" : " | " + parts.map { "\($0.name) \(Int($0.megabytes))" }.joined(separator: ", ")
    }

    /// Rows look like `3775 MB   0 B   2400 KB   120   IOAccelerator (graphics)`.
    static func parse(_ output: String) -> [(name: String, megabytes: Double)] {
        let units = ["B": 1.0 / 1_048_576, "KB": 1.0 / 1024, "MB": 1, "GB": 1024]
        return output.split(separator: "\n").compactMap { line in
            let words = line.split(separator: " ")
            guard words.count >= 8, let amount = Double(words[0]), let unit = units[String(words[1])],
                  Int(words[6]) != nil else { return nil }
            let name = words[7...].joined(separator: " ")
            let megabytes = amount * unit
            return name == "TOTAL" || megabytes < smallestPart ? nil : (name, megabytes)
        }
    }
}

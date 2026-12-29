import Foundation

/// Starts a program that keeps running after Bridge quits, and tells how it ended.
public struct DetachedLaunch {
    public let log: URL
    let statusFile: URL
    let pid: pid_t

    /// Output goes to `log`; the exit status is written to `statusFile`.
    public init(_ program: URL, arguments: [String], log: URL, statusFile: URL) throws {
        try? FileManager.default.createDirectory(
            at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: statusFile)
        // Paths are passed as arguments: the inner shell does not see the outer one's variables.
        let script = """
        nohup /bin/sh -c 'log="$1"; status="$2"; shift 2; "$@" >"$log" 2>&1; echo $? >"$status"' \
        bridge-launcher "$@" </dev/null >/dev/null 2>&1 &
        echo $!
        """
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "sh", log.path, statusFile.path, program.path] + arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw CocoaError(.executableLoad)
        }
        self.pid = pid
        self.log = log
        self.statusFile = statusFile
    }

    private var writtenStatus: Int32? {
        (try? String(contentsOf: statusFile, encoding: .utf8))
            .flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    /// Nil while the program runs. A launcher that vanished without a status counts as failed.
    public func exitStatus() -> Int32? {
        if let status = writtenStatus { return status }
        if kill(pid, 0) == 0 || errno == EPERM { return nil }
        // It may have finished between the two checks.
        return writtenStatus ?? -1
    }
}

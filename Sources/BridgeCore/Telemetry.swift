import Darwin
import Foundation
import notify

public struct ProcessSample: Equatable {
    public var footprint: UInt64
    public var cpuSeconds: Double
    public var pageins: UInt64

    public init(footprint: UInt64, cpuSeconds: Double, pageins: UInt64) {
        self.footprint = footprint
        self.cpuSeconds = cpuSeconds
        self.pageins = pageins
    }
}

public struct TopCPUProcess: Equatable {
    public let pid: pid_t
    public let cpuPercent: Double
    public let rssMB: Int
    public let command: String
}

public enum ProcessProbe {
    static let timebase: Double = {
        var t = mach_timebase_info_data_t()
        mach_timebase_info(&t)
        return Double(t.numer) / Double(t.denom) / 1e9
    }()

    public static func sample(_ pid: pid_t) -> ProcessSample? {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        guard status == 0 else { return nil }
        return ProcessSample(
            footprint: info.ri_phys_footprint,
            cpuSeconds: Double(info.ri_user_time + info.ri_system_time) * timebase,
            pageins: info.ri_pageins
        )
    }

    /// `argv` and environment strings of a process owned by this user.
    public static func arguments(_ pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return [] }
        return buffer[4..<size].split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Parses `KEY=VALUE` environment entries out of `arguments(_:)`.
    public static func environment(from arguments: [String]) -> [String: String] {
        var env: [String: String] = [:]
        for item in arguments {
            guard let eq = item.firstIndex(of: "="), eq != item.startIndex else { continue }
            let key = String(item[..<eq])
            let val = String(item[item.index(after: eq)...])
            env[key] = val
        }
        return env
    }

    /// Unix PIDs of every process belonging to a bottle (`WINEPREFIX=<prefix>`),
    /// including `wineserver`.
    public static func pids(inPrefix prefix: String) -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 8192)
        let bytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, Int32(pids.count * 4))
        guard bytes > 0 else { return [] }
        let marker = "WINEPREFIX=" + prefix
        return pids.prefix(Int(bytes) / 4).filter { $0 > 0 && arguments($0).contains(marker) }
    }

    /// Whether a process is running under Rosetta 2 (`P_TRANSLATED`).
    public static func isTranslated(_ pid: pid_t) -> Bool {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return false }
        return info.kp_proc.p_flag & 0x20000 != 0 // P_TRANSLATED in <sys/proc.h>
    }

    /// Files mapped into the process: proves which graphics layer actually loaded.
    public static func mappedFiles(_ pid: pid_t) -> Set<String> {
        var out = Set<String>()
        var address: UInt64 = 0
        var info = proc_regionwithpathinfo()
        let size = Int32(MemoryLayout<proc_regionwithpathinfo>.size)
        while proc_pidinfo(pid, PROC_PIDREGIONPATHINFO, address, &info, size) > 0 {
            let path = withUnsafeBytes(of: &info.prp_vip.vip_path) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            if !path.isEmpty { out.insert(path) }
            let next = info.prp_prinfo.pri_address &+ info.prp_prinfo.pri_size
            if next <= address { break }
            address = next
        }
        return out
    }

    /// Identifies the loaded DirectX-to-Metal translation library from mapped files.
    public static func detectedGraphicsLayer(mappedFiles: Set<String>) -> String? {
        if mappedFiles.contains(where: { $0.hasSuffix("/winemetal.so") }) { return "dxmt" }
        if mappedFiles.contains(where: { $0.hasSuffix("/libd3dshared.dylib") || $0.contains("D3DMetal.framework") }) {
            return "d3dmetal"
        }
        if mappedFiles.contains(where: { $0.hasSuffix("/libMoltenVK.dylib") }) { return "dxvk/vulkan" }
        return nil
    }

    /// Snapshot of highest-CPU processes currently running (to flag background watt hogs).
    public static func topCPUProcesses(limit: Int = 5, minCPU: Double = 5.0) -> [TopCPUProcess] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-Arco", "pid,%cpu,rss,comm"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let lines = String(decoding: data, as: UTF8.self).components(separatedBy: .newlines).dropFirst()
        var out: [TopCPUProcess] = []
        for line in lines {
            let parts = line.trimmingCharacters(in: .whitespaces).split(maxSplits: 3, omittingEmptySubsequences: true) { $0.isWhitespace }
            guard parts.count == 4,
                  let pid = pid_t(parts[0]),
                  let cpu = Double(parts[1]),
                  let rssKB = Int(parts[2]),
                  cpu >= minCPU
            else { continue }
            out.append(TopCPUProcess(pid: pid, cpuPercent: cpu, rssMB: rssKB / 1024, command: String(parts[3])))
            if out.count >= limit { break }
        }
        return out
    }
}

public enum SystemProbe {
    /// 0 nominal, 1 moderate, 2 heavy, 3 trapping, 4 sleeping (`<libkern/OSThermalNotification.h>`).
    public static func thermalPressure() -> Int? {
        var token: Int32 = 0
        var state: UInt64 = 0
        guard notify_register_check("com.apple.system.thermalpressurelevel", &token) == 0 else { return nil }
        defer { notify_cancel(token) }
        return notify_get_state(token, &state) == 0 ? Int(state) : nil
    }

    public static func thermalLabel(_ level: Int?) -> String {
        switch level {
        case 0?: return "0 (nominal)"
        case 1?: return "1 (moderate)"
        case 2?: return "2 (heavy, throttling)"
        case 3?: return "3 (trapping, severe)"
        case 4?: return "4 (sleeping, critical)"
        case let other?: return "\(other)"
        case nil: return "unknown"
        }
    }

    public static func swapUsed() -> UInt64 {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 ? usage.xsu_used : 0
    }

    public static func physicalMemory() -> UInt64 {
        ProcessInfo.processInfo.physicalMemory
    }

    /// Reads Apple GPU device utilization % (0–100) from `ioreg -rc IOAccelerator` without sudo.
    public static func gpuUtilization() -> Int? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        process.arguments = ["-r", "-d", "1", "-w", "0", "-c", "IOAccelerator"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        return parseGPUUtilization(from: text)
    }

    static func parseGPUUtilization(from ioregOutput: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: #""Device Utilization %"=(\d+)"#) else { return nil }
        let ns = ioregOutput as NSString
        guard let match = regex.firstMatch(in: ioregOutput, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        return Int(ns.substring(with: match.range(at: 1)))
    }

    /// Returns bytes used by DXMT and D3DMetal Metal shader caches under `DARWIN_USER_CACHE_DIR`.
    public static func shaderCacheSizes(fileManager: FileManager = .default) -> (dxmtBytes: UInt64, d3dmetalBytes: UInt64, cacheRoot: URL?) {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        let len = confstr(_CS_DARWIN_USER_CACHE_DIR, &buf, buf.count)
        guard len > 0 else { return (0, 0, nil) }
        let root = URL(fileURLWithPath: String(cString: buf), isDirectory: true)
        let dxmt = directorySize(root.appendingPathComponent("dxmt", isDirectory: true), fileManager: fileManager)
        let d3dm = directorySize(root.appendingPathComponent("d3dm", isDirectory: true), fileManager: fileManager)
        return (dxmt, d3dm, root)
    }

    private static func directorySize(_ dir: URL, fileManager: FileManager) -> UInt64 {
        guard fileManager.fileExists(atPath: dir.path),
              let enumerator = fileManager.enumerator(
                at: dir, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        else { return 0 }
        var total: UInt64 = 0
        for case let file as URL in enumerator {
            guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize
            else { continue }
            total += UInt64(max(0, size))
        }
        return total
    }
}

/// One `metal-HUD:` line from the game's stderr when `MTL_HUD_ENABLED=1` and `MTL_HUD_LOG_ENABLED=1`.
public struct HUDLine: Equatable {
    public let pid: pid_t
    public let time: Date
    public let frame: Int
    public let intervals: [Double]
    public let gpu: [Double]

    static let pattern = try! NSRegularExpression(pattern: #"^(\S+ \S+) \S+\[(\d+):\d+\] metal-HUD: (.+)$"#)
    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    public init?(_ line: String) {
        let ns = line as NSString
        guard let m = Self.pattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
              let pid = pid_t(ns.substring(with: m.range(at: 2))),
              let time = Self.clock.date(from: ns.substring(with: m.range(at: 1)))
        else { return nil }
        let v = ns.substring(with: m.range(at: 3)).split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard v.count >= 5 else { return nil }
        let pairs = Array(v.dropFirst(3))
        self.pid = pid
        self.time = time
        self.frame = Int(v[0])
        self.intervals = stride(from: 0, to: pairs.count - 1, by: 2).map { pairs[$0] }
        self.gpu = stride(from: 1, to: pairs.count, by: 2).map { pairs[$0] }
    }
}

/// Aggregated frame-rate and frame-pacing metrics computed from parsed `HUDLine`s.
public struct FrameStats: Equatable {
    public let renderedFPS: Double
    public let p99Interval: Double
    public let onePercentLow: Double
    public let hitchesPerMinute: Double
    public let medianGPU: Double
    public let sampleCount: Int
    public let durationSeconds: Double

    public init?(_ lines: [HUDLine]) {
        guard let first = lines.first, let last = lines.last else { return nil }
        let wall = last.time.timeIntervalSince(first.time)
        guard wall > 0, last.frame > first.frame else { return nil }
        let intervals = lines.dropFirst().flatMap(\.intervals).sorted()
        let gpu = lines.dropFirst().flatMap(\.gpu).sorted()
        guard !intervals.isEmpty, !gpu.isEmpty else { return nil }
        // Some configurations print every frame sample twice; comparing summed
        // frame intervals against wall-clock time reveals the duplication factor.
        let copies = max(1.0, (intervals.reduce(0, +) / 1000.0 / wall).rounded())
        renderedFPS = Double(last.frame - first.frame) / wall
        p99Interval = intervals[Int(Double(intervals.count - 1) * 0.99)]
        let worst = intervals.suffix(max(1, intervals.count / 100))
        onePercentLow = 1000.0 * Double(worst.count) / worst.reduce(0, +)
        hitchesPerMinute = Double(intervals.filter { $0 > 50 }.count) / copies / wall * 60.0
        medianGPU = gpu[gpu.count / 2]
        sampleCount = Int((Double(intervals.count) / copies).rounded())
        durationSeconds = wall
    }
}

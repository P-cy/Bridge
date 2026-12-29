import Foundation

/// Live telemetry sampler and cold-vs-sustained benchmark analyzer (`bridge bench`).
public struct BenchTick: Equatable {
    public let elapsedSeconds: Double
    public let thermalPressure: Int?
    public let gpuUtilization: Int?
    public let footprintMB: Double
    public let swapMB: Double
    public let windowFPS: Double?
    public let windowGPUms: Double?
}

public struct BenchWindowReport: Equatable {
    public let label: String
    public let frameStats: FrameStats?
    public let maxThermalPressure: Int?
    public let peakFootprintMB: Double
    public let swapDeltaMB: Double
    public let medianGPUUtilization: Int?
}

public struct BenchSummary: Equatable {
    public let durationSeconds: Double
    public let totalSamples: Int
    public let overall: BenchWindowReport
    public let coldFirst60s: BenchWindowReport?
    public let sustainedLast5m: BenchWindowReport?
}

public enum Bench {
    /// Toggles `MTL_HUD_ENABLED=1` and `MTL_HUD_LOG_ENABLED=1` on a bottle so
    /// Metal frame times are logged to stderr (`steam.log` / `run.log`).
    public static func configureHUD(
        bottleName: String,
        enabled: Bool,
        store: BottleStore = .default()
    ) throws -> Bottle {
        var bottle = try store.load(bottleName)
        if enabled {
            bottle.config.environment["MTL_HUD_ENABLED"] = "1"
            bottle.config.environment["MTL_HUD_LOG_ENABLED"] = "1"
        } else {
            bottle.config.environment["MTL_HUD_ENABLED"] = nil
            bottle.config.environment["MTL_HUD_LOG_ENABLED"] = nil
        }
        try store.save(bottle)
        return bottle
    }

    /// Computes cold (first 60s), sustained (last 5 min), and overall summaries
    /// from collected ticks and parsed HUD lines.
    public static func summarize(
        ticks: [BenchTick],
        hudLines: [HUDLine],
        startDate: Date
    ) -> BenchSummary {
        let duration = ticks.last?.elapsedSeconds ?? 0
        let startSwap = ticks.first?.swapMB ?? 0

        func window(_ label: String, from lo: Double, to hi: Double) -> BenchWindowReport {
            let subTicks = ticks.filter { $0.elapsedSeconds >= lo && $0.elapsedSeconds <= hi }
            let subHUD = hudLines.filter {
                let dt = $0.time.timeIntervalSince(startDate)
                return dt >= lo && dt <= hi
            }
            let maxP = subTicks.compactMap(\.thermalPressure).max()
            let peakMem = subTicks.map(\.footprintMB).max() ?? 0
            let swapBase = subTicks.first?.swapMB ?? startSwap
            let swapEnd = subTicks.last?.swapMB ?? swapBase
            let gpus = subTicks.compactMap(\.gpuUtilization).sorted()
            let medGPU = gpus.isEmpty ? nil : gpus[gpus.count / 2]
            return BenchWindowReport(
                label: label,
                frameStats: FrameStats(subHUD),
                maxThermalPressure: maxP,
                peakFootprintMB: peakMem,
                swapDeltaMB: swapEnd - swapBase,
                medianGPUUtilization: medGPU
            )
        }

        let overall = window("overall", from: 0, to: max(duration, 1))
        let cold: BenchWindowReport? = duration >= 60 ? window("cold (0-60s)", from: 0, to: 60) : nil
        let sustained: BenchWindowReport? = duration >= 360
            ? window("sustained (last 5m)", from: max(0, duration - 300), to: duration)
            : nil
        return BenchSummary(
            durationSeconds: duration,
            totalSamples: ticks.count,
            overall: overall,
            coldFirst60s: cold,
            sustainedLast5m: sustained
        )
    }

    /// Formats one `BenchWindowReport` as a concise human-readable block.
    public static func format(_ report: BenchWindowReport) -> String {
        var lines = ["[\(report.label)]"]
        if let f = report.frameStats {
            lines.append(String(
                format: "  fps: %.1f avg | 1%% low: %.1f | p99: %.1f ms | hitches(>50ms): %.1f/min | median GPU: %.1f ms",
                f.renderedFPS, f.onePercentLow, f.p99Interval, f.hitchesPerMinute, f.medianGPU))
        } else {
            lines.append("  fps: no HUD data (ensure 'bridge bench setup <bottle> on' before starting the game)")
        }
        let gpuText = report.medianGPUUtilization.map { "\($0)%" } ?? "?"
        lines.append(String(
            format: "  thermal max: %@ | GPU util: %@ | peak RSS: %.0f MB | swap delta: %+.0f MB",
            SystemProbe.thermalLabel(report.maxThermalPressure), gpuText, report.peakFootprintMB, report.swapDeltaMB))
        return lines.joined(separator: "\n")
    }

    /// Matches live PIDs inside `bottle` whose argv contains `exeName` (case-insensitive).
    public static func matchingPIDs(in bottle: Bottle, exeName: String) -> Set<pid_t> {
        let needle = exeName.lowercased()
        let pids = ProcessProbe.pids(inPrefix: bottle.url.path)
        var out = Set<pid_t>()
        for pid in pids {
            let args = ProcessProbe.arguments(pid)
            for arg in args where !arg.contains("=") {
                if arg.lowercased().hasSuffix(needle) {
                    out.insert(pid)
                    break
                }
            }
        }
        return out
    }

    /// Runs a live 2-second sampling loop for `durationSeconds`, tailing `logURL`
    /// for `metal-HUD:` lines emitted by `exeName`.
    public static func run(
        bottle: Bottle,
        exeName: String,
        durationSeconds: TimeInterval,
        logURL: URL? = nil,
        csvURL: URL? = nil,
        intervalSeconds: TimeInterval = 2.0,
        onTick: ((BenchTick) -> Void)? = nil
    ) throws -> BenchSummary {
        let logFile = logURL ?? bottle.logs.appendingPathComponent("steam.log")
        let start = Date()
        var fileOffset: UInt64 = 0
        if let attrs = try? FileManager.default.attributesOfItem(atPath: logFile.path),
           let size = attrs[.size] as? UInt64 {
            fileOffset = size
        }

        var ticks: [BenchTick] = []
        var allHUD: [HUDLine] = []
        var csvRows = ["elapsed_s,thermal_pressure,gpu_util_pct,rss_mb,swap_mb,window_fps,window_gpu_ms"]

        while Date().timeIntervalSince(start) < durationSeconds {
            Thread.sleep(forTimeInterval: intervalSeconds)
            let elapsed = Date().timeIntervalSince(start)
            let targetPIDs = matchingPIDs(in: bottle, exeName: exeName)

            var newHUD: [HUDLine] = []
            if let handle = try? FileHandle(forReadingFrom: logFile) {
                defer { try? handle.close() }
                try? handle.seek(toOffset: fileOffset)
                let data = handle.readDataToEndOfFile()
                fileOffset += UInt64(data.count)
                if !data.isEmpty {
                    let chunk = String(decoding: data, as: UTF8.self)
                    for raw in chunk.components(separatedBy: .newlines) {
                        guard let parsed = HUDLine(raw) else { continue }
                        if targetPIDs.isEmpty || targetPIDs.contains(parsed.pid) {
                            newHUD.append(parsed)
                        }
                    }
                }
            }
            allHUD.append(contentsOf: newHUD)

            let footprintBytes = targetPIDs.compactMap { ProcessProbe.sample($0)?.footprint }.reduce(0, +)
            let footprintMB = Double(footprintBytes) / 1_048_576.0
            let swapMB = Double(SystemProbe.swapUsed()) / 1_048_576.0
            let thermal = SystemProbe.thermalPressure()
            let gpu = SystemProbe.gpuUtilization()
            let windowStats = FrameStats(newHUD)
            let tick = BenchTick(
                elapsedSeconds: elapsed,
                thermalPressure: thermal,
                gpuUtilization: gpu,
                footprintMB: footprintMB,
                swapMB: swapMB,
                windowFPS: windowStats?.renderedFPS,
                windowGPUms: windowStats?.medianGPU
            )
            ticks.append(tick)
            onTick?(tick)

            let fpsCol = tick.windowFPS.map { String(format: "%.2f", $0) } ?? ""
            let gpuMsCol = tick.windowGPUms.map { String(format: "%.2f", $0) } ?? ""
            csvRows.append(String(
                format: "%.1f,%@,%@,%.1f,%.1f,%@,%@",
                elapsed,
                thermal.map(String.init) ?? "",
                gpu.map(String.init) ?? "",
                footprintMB,
                swapMB,
                fpsCol,
                gpuMsCol
            ))
        }

        if let csvURL {
            try (csvRows.joined(separator: "\n") + "\n").write(to: csvURL, atomically: true, encoding: .utf8)
        }
        return summarize(ticks: ticks, hudLines: allHUD, startDate: start)
    }
}

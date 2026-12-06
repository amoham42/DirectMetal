import Foundation

// Persistent Hardware Benchmark History Store (append-only JSONL) and Performance Regression
// Comparator built on `BenchmarkScorecard` and `BenchmarkMetric`.

// MARK: - Benchmark model conformances

extension BenchmarkMetric: Equatable {
    static func == (lhs: BenchmarkMetric, rhs: BenchmarkMetric) -> Bool {
        lhs.id == rhs.id && lhs.label == rhs.label && lhs.value == rhs.value
            && lhs.unit == rhs.unit && lhs.detail == rhs.detail
    }
}

extension BenchmarkScorecard: Equatable {
    static func == (lhs: BenchmarkScorecard, rhs: BenchmarkScorecard) -> Bool {
        lhs.schema == rhs.schema && lhs.appVersion == rhs.appVersion
            && lhs.timestampUtc == rhs.timestampUtc && lhs.gpuName == rhs.gpuName
            && lhs.gpuFamily == rhs.gpuFamily && lhs.macosVersion == rhs.macosVersion
            && lhs.macosBuild == rhs.macosBuild && lhs.workingSetGiB == rhs.workingSetGiB
            && lhs.supportsMetal4 == rhs.supportsMetal4 && lhs.metrics == rhs.metrics
    }
}

// MARK: - Comparison models

enum BenchmarkTrendDirection: String, Codable, Equatable, Sendable {
    case improved, regressed, unchanged, noBaseline

    var textBadge: String {
        switch self {
        case .improved: return "IMPROVED"
        case .regressed: return "REGRESSED"
        case .unchanged: return "UNCHANGED"
        case .noBaseline: return "NO BASELINE"
        }
    }

    var markdownBadge: String {
        switch self {
        case .improved: return "✅ Improved"
        case .regressed: return "🔴 Regressed"
        case .unchanged: return "➖ Unchanged"
        case .noBaseline: return "— No Baseline"
        }
    }
}

struct BenchmarkMetricDelta: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let unit: String
    let currentValue: Double
    let baselineValue: Double?
    let deltaPercent: Double?
    let higherIsBetter: Bool
    let trend: BenchmarkTrendDirection
}

struct BenchmarkComparisonReport: Codable, Equatable, Sendable {
    let current: BenchmarkScorecard
    let baseline: BenchmarkScorecard?
    let sameHardwareAndOS: Bool
    let deltas: [BenchmarkMetricDelta]
    let improvedCount: Int
    let regressedCount: Int
    let hasRegressions: Bool
}

// MARK: - Persistent JSONL store & regression comparator

struct BenchmarkHistoryStore: Sendable {
    static let maxEntries = 100
    private static let ioLock = NSLock()
    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    let fileURL: URL

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultSupportRoot().appendingPathComponent("benchmark_history.jsonl")
    }

    init(supportRoot: URL) {
        self.fileURL = supportRoot.appendingPathComponent("benchmark_history.jsonl")
    }

    /// Resolves `<DIRECTMETAL_LIBRARY_DIR or ~/Library/Application Support/DirectMetal>`
    /// matching `LaunchHistoryStore` / `GameLibraryManager.defaultSupportRoot()`.
    static func defaultSupportRoot() -> URL {
        let env = ProcessInfo.processInfo.environment
        if let dir = env["DIRECTMETAL_LIBRARY_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        let home = env["HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser
        return home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("DirectMetal", isDirectory: true)
    }

    /// Appends one compact single-line JSON record and atomically trims to the newest `maxEntries`.
    func append(_ scorecard: BenchmarkScorecard) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let encodedLine = try encoder.encode(scorecard)
        let newline = UInt8(ascii: "\n")

        Self.ioLock.lock()
        defer { Self.ioLock.unlock() }

        let fm = FileManager.default
        try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        var lines: [Data] = []
        if fm.fileExists(atPath: fileURL.path) {
            let existing = try Data(contentsOf: fileURL)
            for slice in existing.split(separator: newline, omittingEmptySubsequences: true) where !Self.isWhitespaceOnly(slice) {
                lines.append(Data(slice))
            }
        }
        lines.append(encodedLine)

        let kept = lines.count > Self.maxEntries ? Array(lines.suffix(Self.maxEntries)) : lines
        var output = Data()
        output.reserveCapacity(kept.reduce(0) { $0 + $1.count + 1 })
        for line in kept {
            output.append(line)
            output.append(newline)
        }
        try output.write(to: fileURL, options: .atomic)
    }

    /// Loads recorded scorecards newest-first; tolerates missing files and malformed JSONL lines.
    func load(limit: Int? = nil) -> [BenchmarkScorecard] {
        if let limit, limit <= 0 { return [] }

        Self.ioLock.lock()
        let rawData = try? Data(contentsOf: fileURL)
        Self.ioLock.unlock()

        guard let data = rawData, !data.isEmpty else { return [] }

        let slices = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
        let decoder = JSONDecoder()
        var scorecards: [BenchmarkScorecard] = []
        scorecards.reserveCapacity(limit.map { min($0, slices.count) } ?? slices.count)

        for slice in slices.reversed() {
            guard !Self.isWhitespaceOnly(slice) else { continue }
            if let card = try? decoder.decode(BenchmarkScorecard.self, from: Data(slice)) {
                scorecards.append(card)
                if let limit, scorecards.count >= limit { break }
            }
        }
        return scorecards
    }

    /// Removes the history JSONL file if present.
    func clear() throws {
        Self.ioLock.lock()
        defer { Self.ioLock.unlock() }

        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path) {
            try fm.removeItem(at: fileURL)
        }
    }

    /// Returns `true` for throughput/rate metrics (`GB/s`, `MB/s`, `MiB/s`, `FPS`, `ops/s`)
    /// and `false` for latency/duration metrics (`ms`, `µs`, `us`, `us/call`, `ns`, `s`).
    static func isHigherBetter(unit: String, metricID: String) -> Bool {
        let u = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "μ", with: "µ")
        let id = metricID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let latencyUnits: Set<String> = [
            "s", "sec", "secs", "second", "seconds", "ms", "msec", "millisecond", "milliseconds",
            "us", "µs", "usec", "microsecond", "microseconds", "ns", "nsec", "nanosecond", "nanoseconds",
            "ps", "cycles",
        ]
        let latencyPrefixes = ["ms/", "msec/", "us/", "µs/", "usec/", "ns/", "nsec/", "s/", "sec/"]
        if latencyUnits.contains(u) || latencyPrefixes.contains(where: { u.hasPrefix($0) })
            || u.contains("millisecond") || u.contains("microsecond") || u.contains("nanosecond") || u.contains("latency")
        {
            return false
        }

        let throughputUnits: Set<String> = [
            "fps", "iops", "flops", "gflops", "tflops", "hz", "khz", "mhz", "ghz",
            "kbps", "mbps", "gbps", "score", "pts", "points",
        ]
        if u.hasSuffix("/s") || u.hasSuffix("/sec") || u.hasSuffix("/second") || throughputUnits.contains(u) {
            return true
        }

        let latencyTokens = ["latency", "duration", "elapsed", "time", "delay", "jitter", "stall", "overhead", "clone", "startup", "boot", "compile"]
        return !latencyTokens.contains(where: { id.contains($0) })
    }

    /// Compares `current` against an optional `baseline` scorecard using `thresholdPercent` (default `5.0%`).
    static func compare(
        current: BenchmarkScorecard,
        against baseline: BenchmarkScorecard?,
        thresholdPercent: Double = 5.0
    ) -> BenchmarkComparisonReport {
        let sameHW = baseline.map {
            current.gpuName == $0.gpuName && current.macosBuild == $0.macosBuild
        } ?? false

        var baselineByID: [String: BenchmarkMetric] = [:]
        if let baseline {
            for metric in baseline.metrics { baselineByID[metric.id] = metric }
        }

        let threshold = thresholdPercent.isFinite ? max(0.0, thresholdPercent) : 5.0
        var deltas: [BenchmarkMetricDelta] = []
        deltas.reserveCapacity(current.metrics.count)
        var improvedCount = 0
        var regressedCount = 0

        for metric in current.metrics {
            let higherIsBetter = isHigherBetter(unit: metric.unit, metricID: metric.id)
            let baseValue = baselineByID[metric.id]?.value
            let deltaPercent: Double?
            let trend: BenchmarkTrendDirection

            if let base = baseValue, base != 0, base.isFinite, metric.value.isFinite {
                let pct = ((metric.value - base) / abs(base)) * 100.0
                deltaPercent = pct
                trend = classifyTrend(deltaPercent: pct, higherIsBetter: higherIsBetter, threshold: threshold)
            } else {
                deltaPercent = nil
                trend = .noBaseline
            }

            if trend == .improved { improvedCount += 1 }
            if trend == .regressed { regressedCount += 1 }

            deltas.append(BenchmarkMetricDelta(
                id: metric.id,
                label: metric.label,
                unit: metric.unit,
                currentValue: metric.value,
                baselineValue: baseValue,
                deltaPercent: deltaPercent,
                higherIsBetter: higherIsBetter,
                trend: trend
            ))
        }

        return BenchmarkComparisonReport(
            current: current,
            baseline: baseline,
            sameHardwareAndOS: sameHW,
            deltas: deltas,
            improvedCount: improvedCount,
            regressedCount: regressedCount,
            hasRegressions: regressedCount > 0
        )
    }

    /// Compares `history[0]` against the most recent earlier entry (preferring matching
    /// `gpuName` + `macosBuild` when `preferSameHardware` is `true`, else `history[1]`).
    static func compareLatest(
        in history: [BenchmarkScorecard],
        preferSameHardware: Bool = true,
        thresholdPercent: Double = 5.0
    ) -> BenchmarkComparisonReport? {
        guard let current = history.first else { return nil }
        let earlier = history.dropFirst()
        let baseline: BenchmarkScorecard?
        if preferSameHardware {
            baseline = earlier.first(where: {
                $0.gpuName == current.gpuName && $0.macosBuild == current.macosBuild
            }) ?? earlier.first
        } else {
            baseline = earlier.first
        }
        return compare(current: current, against: baseline, thresholdPercent: thresholdPercent)
    }

    /// Formats an aligned plain-text CLI comparison report.
    static func formatText(_ report: BenchmarkComparisonReport) -> String {
        let cur = report.current
        var lines: [String] = [
            "DirectMetal Benchmark Comparison (v\(cur.appVersion))",
            "Current:  \(hostSummary(cur)) · \(cur.timestampUtc)",
        ]

        if let base = report.baseline {
            let hwNote = report.sameHardwareAndOS ? "same hardware/OS" : "different hardware/OS"
            lines.append("Baseline: \(hostSummary(base)) · \(base.timestampUtc) [\(hwNote)]")
            let unchanged = report.deltas.filter { $0.trend == .unchanged }.count
            let noBase = report.deltas.filter { $0.trend == .noBaseline }.count
            var summary = "Summary:  \(report.improvedCount) improved · \(report.regressedCount) regressed · \(unchanged) unchanged"
            if noBase > 0 { summary += " · \(noBase) no baseline" }
            if report.hasRegressions { summary += " [REGRESSION DETECTED]" }
            lines.append(summary)
        } else {
            lines.append("Baseline: none (first recorded run)")
            lines.append("Summary:  \(report.deltas.count) metrics · no baseline available")
        }

        lines.append(String(repeating: "-", count: 86))
        lines.append("\(pad("Metric", to: 28))  \(pad("Baseline", to: 14))  \(pad("Current", to: 14))  \(pad("Delta", to: 9))  Status")
        for delta in report.deltas {
            let baseText = delta.baselineValue.map { formatValue($0, unit: delta.unit) } ?? "—"
            let curText = formatValue(delta.currentValue, unit: delta.unit)
            let pctText = formatDeltaPercent(delta.deltaPercent)
            lines.append("\(pad(delta.label, to: 28))  \(pad(baseText, to: 14))  \(pad(curText, to: 14))  \(pad(pctText, to: 9))  \(delta.trend.textBadge)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Formats a GitHub-Flavored Markdown comparison table with Metric, Baseline, Current, Delta %, and Status.
    static func formatMarkdown(_ report: BenchmarkComparisonReport) -> String {
        let cur = report.current
        var lines: [String] = [
            "### DirectMetal Benchmark Comparison (`v\(cur.appVersion)`)",
            "- **Current:** `\(escapeCell(hostSummary(cur)))` (`\(escapeCell(cur.timestampUtc))`)",
        ]

        if let base = report.baseline {
            let hwNote = report.sameHardwareAndOS ? "same hardware/OS" : "different hardware/OS"
            lines.append("- **Baseline:** `\(escapeCell(hostSummary(base)))` (`\(escapeCell(base.timestampUtc))`, \(hwNote))")
            let unchanged = report.deltas.filter { $0.trend == .unchanged }.count
            var summary = "\(report.improvedCount) improved, \(report.regressedCount) regressed, \(unchanged) unchanged"
            if report.hasRegressions { summary += " (**regression detected**)" }
            lines.append("- **Summary:** \(summary)")
        } else {
            lines.append("- **Baseline:** _None (no prior run available)_")
        }

        lines.append("")
        lines.append("| Metric | Baseline | Current | Delta % | Status |")
        lines.append("| :--- | ---: | ---: | ---: | :--- |")

        for delta in report.deltas {
            let metricCell = "**\(escapeCell(delta.label))**"
            let baseCell = delta.baselineValue.map { "`\(escapeCell(formatValue($0, unit: delta.unit)))`" } ?? "—"
            let curCell = "`\(escapeCell(formatValue(delta.currentValue, unit: delta.unit)))`"
            let pctCell = delta.deltaPercent != nil ? "`\(formatDeltaPercent(delta.deltaPercent))`" : "—"
            lines.append("| \(metricCell) | \(baseCell) | \(curCell) | \(pctCell) | \(delta.trend.markdownBadge) |")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Private helpers

    private static func classifyTrend(deltaPercent: Double, higherIsBetter: Bool, threshold: Double) -> BenchmarkTrendDirection {
        if deltaPercent == 0 { return .unchanged }
        let favorable = higherIsBetter ? deltaPercent : -deltaPercent
        if threshold == 0 { return favorable > 0 ? .improved : .regressed }
        if favorable >= threshold { return .improved }
        if favorable <= -threshold { return .regressed }
        return .unchanged
    }

    private static func isWhitespaceOnly(_ slice: Data.SubSequence) -> Bool {
        slice.allSatisfy { $0 == 0x20 || $0 == 0x09 || $0 == 0x0D }
    }

    private static func hostSummary(_ card: BenchmarkScorecard) -> String {
        let mem = String(format: "%.1f", locale: posixLocale, card.workingSetGiB)
        return "\(card.gpuName) (\(card.gpuFamily), \(mem) GiB UMA) · macOS \(card.macosVersion) (\(card.macosBuild))"
    }

    private static func formatValue(_ value: Double, unit: String) -> String {
        guard value.isFinite else { return "N/A" }
        var formatted = String(format: "%.3f", locale: posixLocale, abs(value) < 1e-9 ? 0.0 : value)
        while formatted.hasSuffix("0") && !formatted.hasSuffix(".0") { formatted.removeLast() }
        return unit.isEmpty ? formatted : "\(formatted) \(unit)"
    }

    private static func formatDeltaPercent(_ delta: Double?) -> String {
        guard let delta, delta.isFinite else { return "—" }
        return abs(delta) < 0.05 ? "0.0%" : String(format: "%+.1f%%", locale: posixLocale, delta)
    }

    private static func pad(_ text: String, to width: Int) -> String {
        text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
    }

    private static func escapeCell(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "|", with: "\\|")
            .trimmingCharacters(in: .whitespaces)
    }
}

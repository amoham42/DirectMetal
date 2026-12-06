import AppKit
import Foundation
import SwiftUI

// Shader Cache Maintenance & Apple Silicon Benchmark tabs for SystemHealthSheet.
// Provides local Shader Cache inspection/pruning/Finder reveal and on-device Apple Silicon
// microbenchmark execution with Markdown scorecard export.

// MARK: - Models & Markdown export

extension BenchmarkScorecard {
    /// Generates a GitHub-ready Markdown scorecard matching `DirectMetal bench --markdown`.
    func markdownReport() -> String {
        let metalTier = supportsMetal4 ? "Metal 4" : "Metal 3"
        var lines: [String] = [
            "### DirectMetal Apple Silicon Benchmark (`v\(appVersion)`)",
            "- **GPU:** `\(gpuName)` (`\(gpuFamily)`, `\(String(format: "%.1f", workingSetGiB)) GiB` UMA, `\(metalTier)`)",
            "- **macOS:** `\(macosVersion)` (`\(macosBuild)`)",
            "",
            "| Subsystem | Result | Details |",
            "| :--- | ---: | :--- |",
        ]
        for m in metrics {
            let safeDetail = m.detail.replacingOccurrences(of: "|", with: "\\|")
            lines.append("| **\(m.label)** | **`\(m.value) \(m.unit)`** | \(safeDetail) |")
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }
}

struct ShaderCacheSnapshot: Sendable {
    let rootPath: String
    let hostCacheKey: String
    let entries: [ShaderCacheLocalEntry]
    let totalBytes: UInt64
    let totalFiles: Int
    let staleCount: Int
    let reclaimableBytes: UInt64
    let reclaimableFiles: Int
}

struct CacheBannerNotice: Equatable {
    let message: String
    let isError: Bool
}

// MARK: - Shader Cache probe (off-main-thread work)

enum ShaderCacheProbe {
    /// Reads local shader cache entries and computes stale reclaimable space via dry-run prune.
    static func loadShaderCaches() -> ShaderCacheSnapshot {
        let root = RuntimeLauncher.shaderCacheRoot()
        let hostKey = RuntimeLauncher.queryHardwareInfo().cacheKey
        let entries = ShaderCacheManager.listLocalCaches(cacheRoot: root, currentCacheKey: hostKey)
        let totalBytes = entries.reduce(UInt64(0)) { $0 + $1.totalBytes }
        let totalFiles = entries.reduce(0) { $0 + $1.fileCount }
        let preview = try? ShaderCacheManager.pruneStaleCaches(
            dryRun: true,
            cacheRoot: root,
            currentCacheKey: hostKey
        )
        return ShaderCacheSnapshot(
            rootPath: root.path,
            hostCacheKey: hostKey,
            entries: entries,
            totalBytes: totalBytes,
            totalFiles: totalFiles,
            staleCount: preview?.removedEntries.count ?? 0,
            reclaimableBytes: preview?.reclaimedBytes ?? 0,
            reclaimableFiles: preview?.reclaimedFiles ?? 0
        )
    }

    static func loadShaderCachesAsync(completion: @escaping (ShaderCacheSnapshot) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let snap = loadShaderCaches()
            DispatchQueue.main.async {
                completion(snap)
            }
        }
    }
}

// MARK: - Shader Cache Maintenance tab

struct ShaderCacheMaintenanceTab: View {
    @ObservedObject var vm: DirectMetalViewModel
    @Binding var cacheSnapshot: ShaderCacheSnapshot?
    @Binding var isLoadingCaches: Bool
    @Binding var isPruningCaches: Bool
    @Binding var cacheBanner: CacheBannerNotice?

    @State private var isVerifyingCache: Bool = false
    @State private var verificationReport: ShaderCacheVerificationReport? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: DMSpacing.md) {
            cacheSummaryHeader
                .padding(.horizontal, DMSpacing.xl - 4)
                .padding(.top, DMSpacing.lg)

            if let banner = cacheBanner {
                let tone: DMTone = banner.isError ? .warning : .success
                HStack(spacing: DMSpacing.sm) {
                    Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(tone.foreground)
                    Text(banner.message)
                        .font(DMFont.rowLabel)
                        .monospacedDigit()
                        .foregroundStyle(DMColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: DMSpacing.sm)
                    if let report = verificationReport, !report.isHealthy {
                        Button {
                            quarantineCorruptShaderFiles(report)
                        } label: {
                            Label("Quarantine \(report.issues.count)", systemImage: "bandage")
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                        .tint(DMColor.warning)
                        .disabled(isVerifyingCache || isPruningCaches)
                        .help("Move corrupt or broken shader files into _quarantine without deleting healthy caches")
                    }
                    Button {
                        cacheBanner = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(DMColor.inkMuted)
                }
                .padding(.horizontal, DMSpacing.md)
                .padding(.vertical, DMSpacing.sm)
                .background(tone.fill, in: RoundedRectangle(cornerRadius: DMRadius.sm + 2, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DMRadius.sm + 2, style: .continuous)
                        .strokeBorder(tone.stroke, lineWidth: 1)
                )
                .padding(.horizontal, DMSpacing.xl - 4)
            }

            if isLoadingCaches && cacheSnapshot == nil {
                VStack(spacing: DMSpacing.md) {
                    ProgressView()
                    Text("Scanning local Metal shader caches…")
                        .font(DMFont.rowLabel)
                        .foregroundStyle(DMColor.inkMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let snap = cacheSnapshot, !snap.entries.isEmpty {
                ScrollView {
                    DMSection(
                        "Cache Directories",
                        systemImage: "square.stack.3d.up",
                        caption: "\(snap.entries.count) director\(snap.entries.count == 1 ? "y" : "ies")"
                    ) {
                        DMCard(padding: 0) {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(snap.entries.enumerated()), id: \.element.id) { index, entry in
                                    ShaderCacheEntryRow(entry: entry)
                                    if index < snap.entries.count - 1 {
                                        DMHairline().padding(.leading, DMSpacing.lg + 28)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, DMSpacing.xl - 4)
                    .padding(.top, DMSpacing.xs)
                    .padding(.bottom, DMSpacing.lg)
                }
            } else {
                VStack(spacing: DMSpacing.sm) {
                    Image(systemName: "square.stack.3d.up.slash")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(DMColor.inkFaint)
                    Text("No Local Shader Caches Yet")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Compiled Metal shader pipelines will appear here after you launch a game or import a verified .dmcache.tar.gz archive.")
                        .font(DMFont.rowLabel)
                        .foregroundStyle(DMColor.inkMuted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var cacheSummaryHeader: some View {
        let totalMiB = formatMiB(cacheSnapshot?.totalBytes ?? 0)
        let reclaimableMiB = formatMiB(cacheSnapshot?.reclaimableBytes ?? 0)
        let entryCount = cacheSnapshot?.entries.count ?? 0
        let totalFiles = cacheSnapshot?.totalFiles ?? 0
        let staleCount = cacheSnapshot?.staleCount ?? 0
        let hostKey = cacheSnapshot?.hostCacheKey ?? vm.gpuInfo.cacheKey

        return DMSection(title: "Shader Cache", systemImage: "internaldrive") {
            Button {
                refreshShaderCaches()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(isLoadingCaches || isPruningCaches)
            .help("Rescan local shader cache directories")
        } content: {
            DMCard {
                VStack(alignment: .leading, spacing: DMSpacing.md) {
                    VStack(alignment: .leading, spacing: DMSpacing.xs) {
                        HStack(alignment: .firstTextBaseline, spacing: DMSpacing.sm) {
                            Text("\(totalMiB) MiB")
                                .font(.system(size: 20, weight: .semibold).monospacedDigit())
                                .foregroundStyle(DMColor.ink)
                            Text("across \(entryCount) director\(entryCount == 1 ? "y" : "ies") (\(totalFiles) file\(totalFiles == 1 ? "" : "s"))")
                                .font(DMFont.rowLabel)
                                .monospacedDigit()
                                .foregroundStyle(DMColor.inkMuted)
                        }
                        if staleCount > 0 {
                            Label(
                                "\(reclaimableMiB) MiB reclaimable from \(staleCount) stale macOS build cache\(staleCount == 1 ? "" : "s")",
                                systemImage: "sparkles"
                            )
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(DMColor.warning)
                        } else {
                            Label(
                                "0.00 MiB reclaimable — no stale macOS build caches",
                                systemImage: "checkmark.circle"
                            )
                            .font(DMFont.rowCaption.monospacedDigit())
                            .foregroundStyle(DMColor.inkMuted)
                        }
                    }

                    DMHairline()

                    HStack(spacing: DMSpacing.sm) {
                        Button(role: .destructive) {
                            pruneStaleCaches()
                        } label: {
                            if isPruningCaches {
                                HStack(spacing: 5) {
                                    ProgressView().controlSize(.mini)
                                    Text("Pruning…")
                                }
                            } else {
                                Label("Prune Stale Builds", systemImage: "trash")
                            }
                        }
                        .buttonStyle(DMSecondaryButtonStyle())
                        .disabled(staleCount == 0 || isPruningCaches || isLoadingCaches)
                        .help(staleCount == 0
                              ? "No stale macOS build caches to prune"
                              : "Remove \(staleCount) stale build cache\(staleCount == 1 ? "" : "s") (\(reclaimableMiB) MiB); current and generic caches are kept")

                        Button {
                            verifyShaderCacheIntegrity()
                        } label: {
                            if isVerifyingCache {
                                HStack(spacing: 5) {
                                    ProgressView().controlSize(.mini)
                                    Text("Verifying…")
                                }
                            } else {
                                Label("Verify Integrity", systemImage: "checkmark.shield")
                            }
                        }
                        .buttonStyle(DMSecondaryButtonStyle())
                        .disabled(isVerifyingCache || isPruningCaches || isLoadingCaches)
                        .help("Scan local shader caches for zero-byte, truncated, invalid .metallib, or broken symlink files")

                        Button {
                            revealShaderCacheInFinder()
                        } label: {
                            Label("Reveal in Finder", systemImage: "folder")
                        }
                        .buttonStyle(DMSecondaryButtonStyle())
                        .help("Open the DirectMetal shader cache directory in Finder")

                        Spacer(minLength: DMSpacing.sm)

                        Text("Host key: \(hostKey)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(DMColor.inkFaint)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }

    private func refreshShaderCaches() {
        guard !isLoadingCaches else { return }
        isLoadingCaches = true
        ShaderCacheProbe.loadShaderCachesAsync { snap in
            self.cacheSnapshot = snap
            self.isLoadingCaches = false
            self.vm.refreshShaderCache()
        }
    }

    private func pruneStaleCaches() {
        guard !isPruningCaches else { return }
        isPruningCaches = true
        cacheBanner = nil
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let res = try ShaderCacheManager.pruneStaleCaches(dryRun: false)
                let updated = ShaderCacheProbe.loadShaderCaches()
                let mib = String(format: "%.2f", Double(res.reclaimedBytes) / (1024.0 * 1024.0))
                let count = res.removedEntries.count
                let msg = count > 0
                    ? "Pruned \(count) stale build cache\(count == 1 ? "" : "s") (\(res.reclaimedFiles) file\(res.reclaimedFiles == 1 ? "" : "s")), reclaiming \(mib) MiB."
                    : "No stale build caches needed pruning."
                DispatchQueue.main.async {
                    self.cacheSnapshot = updated
                    self.isPruningCaches = false
                    self.cacheBanner = CacheBannerNotice(message: msg, isError: false)
                    self.vm.refreshShaderCache()
                    self.vm.statusMessage = msg
                }
            } catch {
                let msg = "Failed to prune stale shader caches: \(error.localizedDescription)"
                let updated = ShaderCacheProbe.loadShaderCaches()
                DispatchQueue.main.async {
                    self.cacheSnapshot = updated
                    self.isPruningCaches = false
                    self.cacheBanner = CacheBannerNotice(message: msg, isError: true)
                    self.vm.refreshShaderCache()
                }
            }
        }
    }

    private func revealShaderCacheInFinder() {
        let root = RuntimeLauncher.shaderCacheRoot()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        NSWorkspace.shared.open(root)
    }

    private func verifyShaderCacheIntegrity() {
        guard !isVerifyingCache else { return }
        isVerifyingCache = true
        cacheBanner = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let report = ShaderCacheVerifier.verify()
            let msg: String
            if report.isHealthy {
                msg = "Shader cache verified healthy (\(report.totalFilesScanned) file\(report.totalFilesScanned == 1 ? "" : "s") scanned, 0 issues)."
            } else {
                msg = "Detected \(report.issues.count) corrupt or invalid shader cache item\(report.issues.count == 1 ? "" : "s") across \(report.totalFilesScanned) scanned files."
            }
            DispatchQueue.main.async {
                self.verificationReport = report
                self.isVerifyingCache = false
                self.cacheBanner = CacheBannerNotice(message: msg, isError: !report.isHealthy)
                self.vm.statusMessage = msg
            }
        }
    }

    private func quarantineCorruptShaderFiles(_ report: ShaderCacheVerificationReport) {
        guard !isVerifyingCache else { return }
        isVerifyingCache = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let res = try ShaderCacheVerifier.quarantineCorruptFiles(report: report, dryRun: false)
                let updated = ShaderCacheProbe.loadShaderCaches()
                let msg = "Quarantined \(res.movedCount) corrupt shader file\(res.movedCount == 1 ? "" : "s") (\(formatMiB(res.movedBytes)) MiB) to _quarantine."
                DispatchQueue.main.async {
                    self.verificationReport = nil
                    self.cacheSnapshot = updated
                    self.isVerifyingCache = false
                    self.cacheBanner = CacheBannerNotice(message: msg, isError: false)
                    self.vm.refreshShaderCache()
                    self.vm.statusMessage = msg
                }
            } catch {
                let msg = "Failed to quarantine corrupt shader files: \(error.localizedDescription)"
                DispatchQueue.main.async {
                    self.isVerifyingCache = false
                    self.cacheBanner = CacheBannerNotice(message: msg, isError: true)
                }
            }
        }
    }

    private func formatMiB(_ bytes: UInt64) -> String {
        String(format: "%.2f", Double(bytes) / (1024.0 * 1024.0))
    }
}

// MARK: - Apple Silicon Benchmark tab

struct AppleSiliconBenchmarkTab: View {
    @ObservedObject var vm: DirectMetalViewModel
    @Binding var benchmarkScorecard: BenchmarkScorecard?
    @Binding var isRunningBenchmark: Bool

    @State private var copiedBenchmark: Bool = false
    @State private var comparisonReport: BenchmarkComparisonReport? = nil
    @State private var historyCount: Int = 0

    var body: some View {
        let gridColumns = [
            GridItem(.flexible(), spacing: DMSpacing.md),
            GridItem(.flexible(), spacing: DMSpacing.md),
        ]

        return VStack(alignment: .leading, spacing: DMSpacing.md) {
            benchmarkHeader
                .padding(.horizontal, DMSpacing.xl - 4)
                .padding(.top, DMSpacing.lg)

            if isRunningBenchmark && benchmarkScorecard == nil {
                VStack(spacing: DMSpacing.md) {
                    ProgressView()
                    Text("Running on-device Apple Silicon microbenchmarks…")
                        .font(.system(size: 13, weight: .medium))
                    Text("Measuring Metal UMA compute bandwidth, APFS CoW clonefile(2), CryptoKit SHA-256 & PE32+ cache (~1 s)")
                        .font(DMFont.rowCaption)
                        .foregroundStyle(DMColor.inkMuted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let card = benchmarkScorecard {
                ScrollView {
                    VStack(alignment: .leading, spacing: DMSpacing.lg) {
                        DMSection("Results", systemImage: "chart.bar", caption: "\(card.metrics.count) subsystems") {
                            LazyVGrid(columns: gridColumns, spacing: DMSpacing.md) {
                                ForEach(card.metrics, id: \.id) { metric in
                                    let delta = comparisonReport?.deltas.first(where: { $0.id == metric.id })
                                    BenchmarkMetricCard(metric: metric, delta: delta)
                                }
                            }
                            .opacity(isRunningBenchmark ? 0.6 : 1.0)
                            .overlay {
                                if isRunningBenchmark {
                                    HStack(spacing: DMSpacing.sm) {
                                        ProgressView().controlSize(.small)
                                        Text("Running benchmark…")
                                            .font(.system(size: 13, weight: .medium))
                                    }
                                    .padding(.horizontal, DMSpacing.md + 2)
                                    .padding(.vertical, DMSpacing.sm)
                                    .background(.regularMaterial, in: Capsule())
                                    .overlay(Capsule().strokeBorder(DMColor.hairline, lineWidth: 1))
                                }
                            }
                        }

                        DMSection("Host", systemImage: "cpu") {
                            BenchmarkHostFooter(card: card)
                        }
                    }
                    .padding(.horizontal, DMSpacing.xl - 4)
                    .padding(.top, DMSpacing.xs)
                    .padding(.bottom, DMSpacing.lg)
                }
            } else {
                VStack(spacing: DMSpacing.sm) {
                    Image(systemName: "speedometer")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(DMColor.inkFaint)
                    Text("Ready to Benchmark This Mac")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Click Run Benchmark to measure Metal UMA zero-copy bandwidth, APFS CoW clone latency, ARMv8 SHA-256 speed, and cached PE32+ inspection in ~1 second.")
                        .font(DMFont.rowLabel)
                        .foregroundStyle(DMColor.inkMuted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            loadBenchmarkHistory()
        }
    }

    private func loadBenchmarkHistory() {
        DispatchQueue.global(qos: .utility).async {
            let history = BenchmarkHistoryStore().load()
            let report = BenchmarkHistoryStore.compareLatest(in: history)
            DispatchQueue.main.async {
                self.historyCount = history.count
                if self.benchmarkScorecard == nil, let latest = history.first {
                    self.benchmarkScorecard = latest
                }
                if self.comparisonReport == nil {
                    self.comparisonReport = report
                }
            }
        }
    }

    private var benchmarkHeader: some View {
        DMSection("Microbenchmarks", systemImage: "speedometer") {
            DMCard {
                VStack(alignment: .leading, spacing: DMSpacing.md) {
                    Text("Measures Metal UMA zero-copy compute bandwidth, APFS CoW clonefile(2) latency, ARMv8 CryptoKit SHA-256 verification speed, and cached PE32+ inspection latency — runs in ~1 second with no external binaries.")
                        .font(DMFont.rowLabel)
                        .foregroundStyle(DMColor.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)

                    DMHairline()

                    HStack(spacing: DMSpacing.sm) {
                        Button {
                            runBenchmark()
                        } label: {
                            if isRunningBenchmark {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.mini)
                                    Text("Running…")
                                }
                            } else {
                                Label("Run Benchmark", systemImage: "play.fill")
                            }
                        }
                        .buttonStyle(DMSecondaryButtonStyle())
                        .disabled(isRunningBenchmark)
                        .help("Run all 4 on-device Apple Silicon microbenchmarks (~1 second)")

                        Button {
                            copyBenchmarkMarkdown()
                        } label: {
                            Label(
                                copiedBenchmark ? "Copied" : "Copy Markdown Scorecard",
                                systemImage: copiedBenchmark ? "checkmark" : "doc.on.doc"
                            )
                        }
                        .buttonStyle(DMSecondaryButtonStyle())
                        .disabled(benchmarkScorecard == nil || isRunningBenchmark)
                        .help("Copy a GitHub-ready Markdown scorecard matching `DirectMetal bench --markdown`")

                        Spacer(minLength: DMSpacing.sm)

                        if let card = benchmarkScorecard {
                            let histSuffix = historyCount > 1 ? " · \(historyCount) runs saved" : ""
                            Text("v\(card.appVersion) · \(card.metrics.count) metrics\(histSuffix)")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(DMColor.inkFaint)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
    }

    private func runBenchmark() {
        guard !isRunningBenchmark else { return }
        isRunningBenchmark = true
        copiedBenchmark = false
        DispatchQueue.global(qos: .userInitiated).async {
            let store = BenchmarkHistoryStore()
            let prior = store.load()
            let card = DirectMetalBenchmark.runAll()
            try? store.append(card)
            let updated = [card] + prior
            let report = BenchmarkHistoryStore.compareLatest(in: updated)
            DispatchQueue.main.async {
                self.benchmarkScorecard = card
                self.comparisonReport = report
                self.historyCount = min(updated.count, BenchmarkHistoryStore.maxEntries)
                self.isRunningBenchmark = false
                self.vm.statusMessage = "Completed Apple Silicon benchmark scorecard (\(card.metrics.count) subsystems)."
            }
        }
    }

    private func copyBenchmarkMarkdown() {
        guard let card = benchmarkScorecard else { return }
        let report = card.markdownReport()
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(report, forType: .string)
        vm.statusMessage = "Copied Apple Silicon benchmark scorecard Markdown."
        withAnimation { copiedBenchmark = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation { copiedBenchmark = false }
        }
    }
}

// MARK: - Subviews

private struct ShaderCacheEntryRow: View {
    let entry: ShaderCacheLocalEntry

    private var badge: (label: String, color: Color) {
        if !entry.isKnownKeyedEntry {
            return ("Generic", DMColor.inkMuted)
        }
        return entry.matchesHostCacheKey ? ("Current", DMColor.success) : ("Stale Build", DMColor.warning)
    }

    private var badgeTone: DMTone {
        if !entry.isKnownKeyedEntry { return .neutral }
        return entry.matchesHostCacheKey ? .success : .warning
    }

    var body: some View {
        let mib = String(format: "%.2f MiB", Double(entry.totalBytes) / (1024.0 * 1024.0))
        HStack(spacing: DMSpacing.md) {
            Image(systemName: "folder")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(DMColor.inkFaint)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: DMSpacing.xxs) {
                Text(entry.name)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(DMColor.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Text("\(entry.fileCount) file\(entry.fileCount == 1 ? "" : "s")")
                    .font(DMFont.rowCaption)
                    .monospacedDigit()
                    .foregroundStyle(DMColor.inkMuted)
            }

            Spacer(minLength: DMSpacing.md)

            Text(mib)
                .font(DMFont.metric)
                .foregroundStyle(DMColor.ink)

            DMPill(text: badge.label, tone: badgeTone)
                .frame(minWidth: 74, alignment: .trailing)
        }
        .padding(.horizontal, DMSpacing.lg)
        .padding(.vertical, DMSpacing.sm + 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(entry.path)
    }
}

private struct BenchmarkMetricCard: View {
    let metric: BenchmarkMetric
    var delta: BenchmarkMetricDelta? = nil

    private var deltaPill: (label: String, color: Color)? {
        guard let d = delta, let pct = d.deltaPercent, d.trend != .noBaseline else { return nil }
        let sign = pct >= 0 ? "+" : ""
        let text = String(format: "%@%.1f%% vs prev", sign, pct)
        switch d.trend {
        case .improved: return (text, DMColor.success)
        case .regressed: return (text, DMColor.warning)
        case .unchanged: return (text, DMColor.inkMuted)
        case .noBaseline: return nil
        }
    }

    private var deltaTone: DMTone {
        switch delta?.trend {
        case .improved: return .success
        case .regressed: return .warning
        default: return .neutral
        }
    }

    private var visualStyle: (icon: String, tint: Color) {
        switch metric.id {
        case "metal_uma_bandwidth":
            return ("memorychip", DMColor.accent)
        case "apfs_cow_clone":
            return ("doc.on.doc", DMColor.accent)
        case "sha256_verify_throughput":
            return ("checkmark.shield", DMColor.accent)
        case "pe_inspector_cached":
            return ("bolt", DMColor.accent)
        default:
            return ("speedometer", DMColor.accent)
        }
    }

    var body: some View {
        let style = visualStyle
        DMCard {
            VStack(alignment: .leading, spacing: DMSpacing.md - 2) {
                HStack(spacing: DMSpacing.sm) {
                    Image(systemName: style.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(style.tint)
                        .frame(width: 24, height: 24)
                        .background(DMColor.accentSurface, in: RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous))

                    Text(metric.label)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DMColor.ink)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(alignment: .firstTextBaseline, spacing: DMSpacing.sm) {
                    Text("\(metric.value) \(metric.unit)")
                        .font(.system(size: 22, weight: .semibold).monospacedDigit())
                        .foregroundStyle(DMColor.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .textSelection(.enabled)

                    if let pill = deltaPill {
                        DMPill(text: pill.label, tone: deltaTone, monospaced: true)
                    }
                }

                Spacer(minLength: 0)

                Text(metric.detail)
                    .font(DMFont.rowCaption)
                    .monospacedDigit()
                    .foregroundStyle(DMColor.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, minHeight: 90, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxHeight: .infinity)
    }
}

private struct BenchmarkHostFooter: View {
    let card: BenchmarkScorecard

    var body: some View {
        DMCard(padding: DMSpacing.md) {
            HStack(spacing: DMSpacing.md) {
                HStack(spacing: DMSpacing.xs + 2) {
                    Image(systemName: "cpu")
                        .font(.system(size: 11))
                        .foregroundStyle(DMColor.inkFaint)
                    Text("\(card.gpuName) (\(card.gpuFamily))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DMColor.ink)
                        .lineLimit(1)
                }

                DMPill(text: "\(String(format: "%.1f", card.workingSetGiB)) GiB UMA · \(card.supportsMetal4 ? "Metal 4" : "Metal 3")")

                Spacer(minLength: DMSpacing.sm)

                Text("macOS \(card.macosVersion) (\(card.macosBuild))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(DMColor.inkMuted)
                    .lineLimit(1)
                    .textSelection(.enabled)
            }
        }
    }
}

import AppKit
import Foundation
import SwiftUI

// Structured Launch History Store (append-only JSONL) and native macOS 15 SwiftUI
// Launch History Sheet for DirectMetal.

// MARK: - Data model

struct LaunchHistoryEntry: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var timestampUtc: String
    var gameID: String?
    var title: String
    var exePath: String
    var prefixName: String
    var requestedEngine: String
    var activeEngine: String
    var exitCode: Int32?
    var elapsedSeconds: Double
    var sandboxed: Bool
    var cowCloneMs: Double?
    var fpsCap: Int
    var upscaleMode: String
    var failure: String?

    init(
        id: String = UUID().uuidString,
        timestampUtc: String = GameLibraryManager.isoFormatter.string(from: Date()),
        gameID: String? = nil,
        title: String,
        exePath: String,
        prefixName: String,
        requestedEngine: String = "auto",
        activeEngine: String = "arm64ec-fex",
        exitCode: Int32? = nil,
        elapsedSeconds: Double = 0,
        sandboxed: Bool = false,
        cowCloneMs: Double? = nil,
        fpsCap: Int = 0,
        upscaleMode: String = "off",
        failure: String? = nil
    ) {
        self.id = id
        self.timestampUtc = timestampUtc
        self.gameID = gameID
        self.title = title
        self.exePath = exePath
        self.prefixName = prefixName
        self.requestedEngine = requestedEngine
        self.activeEngine = activeEngine
        self.exitCode = exitCode
        self.elapsedSeconds = (elapsedSeconds.isFinite && elapsedSeconds > 0) ? elapsedSeconds : 0
        self.sandboxed = sandboxed
        self.cowCloneMs = cowCloneMs
        self.fpsCap = max(0, min(fpsCap, 360))
        let normalizedUpscale = upscaleMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.upscaleMode = normalizedUpscale.isEmpty ? "off" : normalizedUpscale
        self.failure = failure
    }

    init(from diagnostics: LaunchDiagnostics, fpsCap: Int = 0, upscaleMode: String = "off") {
        self.init(
            id: UUID().uuidString,
            timestampUtc: GameLibraryManager.isoFormatter.string(from: diagnostics.startedAt),
            gameID: diagnostics.gameID.isEmpty ? nil : diagnostics.gameID,
            title: diagnostics.title,
            exePath: diagnostics.exePath,
            prefixName: diagnostics.prefixName,
            requestedEngine: diagnostics.requestedEngine,
            activeEngine: diagnostics.activeEngine,
            exitCode: diagnostics.exitCode,
            elapsedSeconds: diagnostics.elapsedSeconds,
            sandboxed: diagnostics.sandboxed,
            cowCloneMs: diagnostics.cloneMs,
            fpsCap: fpsCap,
            upscaleMode: upscaleMode,
            failure: diagnostics.failure
        )
    }

    var succeeded: Bool { failure == nil && exitCode == 0 }

    var durationLabel: String {
        Self.formatDuration(elapsedSeconds)
    }

    var hasActiveUpscale: Bool {
        let mode = upscaleMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !mode.isEmpty && mode != "off"
    }

    var upscaleDisplayLabel: String {
        switch upscaleMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "quality": return "MetalFX Quality"
        case "balanced": return "MetalFX Balanced"
        case "performance": return "MetalFX Perf"
        case "ultra_performance": return "MetalFX Ultra Perf"
        default: return "MetalFX \(upscaleMode)"
        }
    }

    static func formatDuration(_ seconds: Double) -> String {
        let s = (seconds.isFinite && seconds > 0) ? seconds : 0
        if s < 60.0 {
            return String(format: "%.1f s", s)
        }
        if s < 3600.0 {
            let total = Int(s.rounded(.down))
            let mins = total / 60
            let rem = total % 60
            return "\(mins)m \(rem)s"
        }
        let hrs = s / 3600.0
        return String(format: "%.1f hrs", hrs)
    }
}

// MARK: - JSONL persistence store

final class LaunchHistoryStore: Sendable {
    static let maxEntries = 200
    private static let ioLock = NSLock()

    let historyURL: URL

    init(supportRoot: URL? = nil) {
        let root = supportRoot ?? GameLibraryManager.defaultSupportRoot()
        self.historyURL = root.appendingPathComponent("launch_history.jsonl")
    }

    /// Appends one compact JSONL line, creating parent directories as needed, and atomically trims
    /// the file to the newest `maxEntries` lines whenever the line count exceeds `maxEntries`.
    func append(_ entry: LaunchHistoryEntry) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var lineData = try? enc.encode(entry) else { return }
        let newline = UInt8(ascii: "\n")
        lineData.append(newline)

        Self.ioLock.lock()
        defer { Self.ioLock.unlock() }

        let fm = FileManager.default
        let parentDir = historyURL.deletingLastPathComponent()
        try? fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        if !fm.fileExists(atPath: historyURL.path) {
            try? lineData.write(to: historyURL, options: .atomic)
            return
        }

        if let handle = try? FileHandle(forUpdating: historyURL) {
            var appended = false
            do {
                let endOffset = try handle.seekToEnd()
                if endOffset > 0 {
                    try handle.seek(toOffset: endOffset - 1)
                    if let lastByte = try handle.read(upToCount: 1)?.first, lastByte != newline {
                        try handle.seekToEnd()
                        try handle.write(contentsOf: Data([newline]))
                    } else {
                        try handle.seekToEnd()
                    }
                }
                try handle.write(contentsOf: lineData)
                appended = true
            } catch {
                appended = false
            }
            try? handle.close()
            if !appended {
                var combined = (try? Data(contentsOf: historyURL)) ?? Data()
                if let last = combined.last, last != newline {
                    combined.append(newline)
                }
                combined.append(lineData)
                try? combined.write(to: historyURL, options: .atomic)
            }
        } else {
            var combined = (try? Data(contentsOf: historyURL)) ?? Data()
            if let last = combined.last, last != newline {
                combined.append(newline)
            }
            combined.append(lineData)
            try? combined.write(to: historyURL, options: .atomic)
        }

        trimIfNeededLocked()
    }

    /// Reads JSONL line-by-line tolerantly (skipping blank and malformed lines), returning newest
    /// entries first, capped to `limit`.
    func load(limit: Int = 200) -> [LaunchHistoryEntry] {
        guard limit > 0 else { return [] }

        Self.ioLock.lock()
        let rawData = try? Data(contentsOf: historyURL)
        Self.ioLock.unlock()

        guard let data = rawData, !data.isEmpty else { return [] }

        let newline = UInt8(ascii: "\n")
        let lines = data.split(separator: newline, omittingEmptySubsequences: true)
        let decoder = JSONDecoder()
        var entries: [LaunchHistoryEntry] = []
        entries.reserveCapacity(min(limit, lines.count))

        for slice in lines.reversed() {
            guard !Self.isWhitespaceOnly(slice) else { continue }
            if let entry = try? decoder.decode(LaunchHistoryEntry.self, from: Data(slice)) {
                entries.append(entry)
                if entries.count >= limit {
                    break
                }
            }
        }
        return entries
    }

    /// Removes `historyURL` cleanly if present.
    func clear() {
        Self.ioLock.lock()
        defer { Self.ioLock.unlock() }

        let fm = FileManager.default
        if fm.fileExists(atPath: historyURL.path) {
            try? fm.removeItem(at: historyURL)
        }
    }

    /// Formats a clean GitHub-ready Markdown table of recent launches with home-redacted paths.
    func markdownReport(limit: Int = 50, home: String = NSHomeDirectory()) -> String {
        Self.markdownReport(entries: load(limit: limit), home: home)
    }

    static func markdownReport(entries: [LaunchHistoryEntry], home: String = NSHomeDirectory()) -> String {
        var lines: [String] = ["# DirectMetal Launch History", ""]
        guard !entries.isEmpty else {
            lines.append("_No launches recorded yet._")
            return lines.joined(separator: "\n") + "\n"
        }

        let succeededCount = entries.reduce(0) { $0 + ($1.succeeded ? 1 : 0) }
        let failedCount = entries.count - succeededCount
        let totalDuration = entries.reduce(0.0) { $0 + $1.elapsedSeconds }
        let launchWord = entries.count == 1 ? "launch" : "launches"
        lines.append(
            "Showing \(entries.count) recent \(launchWord) · \(succeededCount) succeeded, \(failedCount) failed · \(LaunchHistoryEntry.formatDuration(totalDuration)) total"
        )
        lines.append("")
        lines.append("| Time (UTC) | Game | Status | Duration | Engine | Prefix | Options | Executable |")
        lines.append("| --- | --- | --- | --- | --- | --- | --- | --- |")

        for entry in entries {
            let statusText: String
            if entry.succeeded {
                statusText = "Succeeded (exit 0)"
            } else if let failure = entry.failure?.trimmingCharacters(in: .whitespacesAndNewlines), !failure.isEmpty {
                let redactedFailure = LaunchDiagnostics.redactHome(failure, home: home)
                statusText = "Failed: \(redactedFailure)"
            } else if let code = entry.exitCode {
                statusText = "Failed (exit \(code))"
            } else {
                statusText = "Failed"
            }

            var options: [String] = []
            if entry.sandboxed {
                options.append("Seatbelt")
            }
            if let cowMs = entry.cowCloneMs {
                options.append(String(format: "CoW %.2f ms", cowMs))
            }
            if entry.fpsCap > 0 {
                options.append("\(entry.fpsCap) FPS")
            }
            if entry.hasActiveUpscale {
                options.append(entry.upscaleDisplayLabel)
            }
            let optionsCell = options.isEmpty ? "—" : options.joined(separator: ", ")

            let redactedExe = LaunchDiagnostics.redactHome(entry.exePath, home: home)
            let row = [
                "`\(escapeMarkdownCell(entry.timestampUtc))`",
                escapeMarkdownCell(entry.title),
                escapeMarkdownCell(statusText),
                escapeMarkdownCell(entry.durationLabel),
                "`\(escapeMarkdownCell(entry.activeEngine))`",
                "`\(escapeMarkdownCell(entry.prefixName))`",
                escapeMarkdownCell(optionsCell),
                "`\(escapeMarkdownCell(redactedExe))`",
            ].joined(separator: " | ")
            lines.append("| \(row) |")
        }

        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Private helpers

    private func trimIfNeededLocked() {
        guard let fileData = try? Data(contentsOf: historyURL), !fileData.isEmpty else { return }
        let newline = UInt8(ascii: "\n")
        let nonBlankLines = fileData
            .split(separator: newline, omittingEmptySubsequences: true)
            .filter { !Self.isWhitespaceOnly($0) }

        guard nonBlankLines.count > Self.maxEntries else { return }
        let kept = nonBlankLines.suffix(Self.maxEntries)
        var trimmed = Data()
        trimmed.reserveCapacity(kept.reduce(0) { $0 + $1.count + 1 })
        for slice in kept {
            trimmed.append(contentsOf: slice)
            trimmed.append(newline)
        }
        try? trimmed.write(to: historyURL, options: .atomic)
    }

    private static func isWhitespaceOnly(_ slice: Data.SubSequence) -> Bool {
        slice.allSatisfy { byte in
            byte == 0x20 || byte == 0x09 || byte == 0x0D
        }
    }

    private static func escapeMarkdownCell(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "|", with: "\\|")
            .trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - SwiftUI Sheet

private enum LaunchHistoryStatusFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case succeeded = "Succeeded"
    case failed = "Failed"

    var id: String { rawValue }

    var tint: Color {
        switch self {
        case .all: return DMColor.inkMuted
        case .succeeded: return DMColor.success
        case .failed: return DMColor.danger
        }
    }

    func matches(_ entry: LaunchHistoryEntry) -> Bool {
        switch self {
        case .all: return true
        case .succeeded: return entry.succeeded
        case .failed: return !entry.succeeded
        }
    }
}

struct LaunchHistorySheet: View {
    @ObservedObject var vm: DirectMetalViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var entries: [LaunchHistoryEntry] = []
    @State private var hasLoaded: Bool = false
    @State private var isLoading: Bool = false
    @State private var loadGeneration: Int = 0
    @State private var searchText: String = ""
    @State private var statusFilter: LaunchHistoryStatusFilter = .all
    @State private var showClearConfirm: Bool = false
    @State private var copiedMarkdown: Bool = false

    private var succeededCount: Int {
        entries.reduce(0) { $0 + ($1.succeeded ? 1 : 0) }
    }

    private var failedCount: Int {
        entries.count - succeededCount
    }

    private var successRateText: String {
        guard !entries.isEmpty else { return "—" }
        let pct = Int(((Double(succeededCount) / Double(entries.count)) * 100.0).rounded())
        return "\(pct)% success"
    }

    private var successRateColor: Color {
        guard !entries.isEmpty else { return DMColor.inkMuted }
        let rate = Double(succeededCount) / Double(entries.count)
        if rate >= 0.85 { return DMColor.success }
        if rate >= 0.50 { return DMColor.warning }
        return DMColor.danger
    }

    private var totalRecordedSeconds: Double {
        entries.reduce(0.0) { $0 + $1.elapsedSeconds }
    }

    private var searchMatches: [LaunchHistoryEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return entries }
        return entries.filter { entry in
            entry.title.localizedCaseInsensitiveContains(q)
                || entry.exePath.localizedCaseInsensitiveContains(q)
                || entry.activeEngine.localizedCaseInsensitiveContains(q)
                || entry.prefixName.localizedCaseInsensitiveContains(q)
                || (entry.failure?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    private var filteredEntries: [LaunchHistoryEntry] {
        searchMatches.filter(statusFilter.matches)
    }

    private var isFiltering: Bool {
        statusFilter != .all || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func filterCount(_ filter: LaunchHistoryStatusFilter) -> Int {
        searchMatches.reduce(0) { $0 + (filter.matches($1) ? 1 : 0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            titleBar

            VStack(alignment: .leading, spacing: DMSpacing.md) {
                summaryHeader
                    .padding(.horizontal, DMSpacing.xl - 4)
                    .padding(.top, DMSpacing.lg)

                filterToolbar
                    .padding(.horizontal, DMSpacing.xl - 4)

                contentArea
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            footerBar
        }
        .frame(minWidth: 680, idealWidth: 760, minHeight: 480, idealHeight: 560)
        .onAppear {
            if !hasLoaded && !isLoading {
                loadHistory()
            }
        }
        .alert("Clear Launch History?", isPresented: $showClearConfirm) {
            Button("Clear History", role: .destructive) {
                clearHistory()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes all \(entries.count) recorded launch \(entries.count == 1 ? "entry" : "entries") from launch_history.jsonl. Your game library and prefixes will not be affected.")
        }
    }

    // MARK: Title & footer

    private var titleBar: some View {
        DMSheetHeader(
            title: "Launch History",
            subtitle: "Session timings, engines, sandbox status and exit codes for recent launches",
            systemImage: "clock.arrow.circlepath"
        ) {
            DMPill(text: "Last \(LaunchHistoryStore.maxEntries) launches")
        }
    }

    private var footerBar: some View {
        DMSheetFooter {
            HStack(spacing: DMSpacing.sm) {
                Button {
                    copyMarkdown()
                } label: {
                    Label(copiedMarkdown ? "Copied" : "Copy Markdown", systemImage: copiedMarkdown ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(DMSecondaryButtonStyle())
                .disabled(entries.isEmpty)
                .help("Copy recent launch history as a home-redacted Markdown table")

                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    Label("Clear History", systemImage: "trash")
                }
                .buttonStyle(DMSecondaryButtonStyle())
                .disabled(entries.isEmpty || isLoading)
                .help("Delete all recorded launch history entries")
            }
        } trailing: {
            Button("Done") { dismiss() }
                .buttonStyle(DMPrimaryButtonStyle())
                .keyboardShortcut(.cancelAction)
        }
    }

    // MARK: Summary header & filter bar

    private var summaryHeader: some View {
        DMCard(padding: DMSpacing.md + 2) {
            HStack(alignment: .center, spacing: DMSpacing.md + 2) {
                VStack(alignment: .leading, spacing: DMSpacing.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: DMSpacing.sm) {
                        Text("\(entries.count) launch\(entries.count == 1 ? "" : "es")")
                            .font(.system(size: 15, weight: .semibold).monospacedDigit())
                            .foregroundStyle(DMColor.ink)

                        Text("·")
                            .foregroundStyle(DMColor.inkFaint)

                        Text(successRateText)
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(successRateColor)

                        Text("·")
                            .foregroundStyle(DMColor.inkFaint)

                        Text("\(LaunchHistoryEntry.formatDuration(totalRecordedSeconds)) recorded")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(DMColor.ink)
                    }

                    if !entries.isEmpty {
                        let analytics = GameSessionAnalytics.summarize(entries: entries)
                        let cowText = analytics.medianCowCloneMs.map { String(format: " · median CoW %.2f ms", $0) } ?? ""
                        let engineText = " · ARM64EC \(analytics.arm64ecLaunches) / Rosetta \(analytics.rosettaLaunches)"
                        Text("\(succeededCount) succeeded · \(failedCount) failed\(engineText)\(cowText)")
                            .font(DMFont.rowCaption.monospacedDigit())
                            .foregroundStyle(DMColor.inkMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text("Every DirectMetal launch records timing, engine, Seatbelt sandbox, CoW clone time, FPS cap, MetalFX mode, and exit status.")
                            .font(DMFont.rowCaption)
                            .foregroundStyle(DMColor.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: DMSpacing.sm)

                Button {
                    loadHistory()
                } label: {
                    if isLoading {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("Refreshing…")
                        }
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isLoading)
                .help("Reload launch history from disk")
            }
        }
    }

    private var filterToolbar: some View {
        HStack(spacing: DMSpacing.sm + 2) {
            HStack(spacing: DMSpacing.sm) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(DMColor.inkMuted)
                    .font(.system(size: 12, weight: .medium))
                TextField("Search title, path, engine, prefix, or failure…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(DMFont.rowLabel)
                if !searchText.isEmpty {
                    Text("\(filteredEntries.count) of \(entries.count)")
                        .font(DMFont.rowCaption.monospacedDigit())
                        .foregroundStyle(DMColor.inkMuted)
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(DMColor.inkFaint)
                    }
                    .buttonStyle(.plain)
                    .help("Clear search")
                }
            }
            .padding(.horizontal, DMSpacing.sm + 2)
            .padding(.vertical, DMSpacing.sm - 1)
            .background(DMColor.surface, in: RoundedRectangle(cornerRadius: DMRadius.sm + 2, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DMRadius.sm + 2, style: .continuous)
                    .strokeBorder(DMColor.hairline, lineWidth: 1)
            )

            HStack(spacing: 6) {
                ForEach(LaunchHistoryStatusFilter.allCases) { filter in
                    let count = filterCount(filter)
                    let selected = statusFilter == filter
                    let shape = Capsule(style: .continuous)
                    Button {
                        statusFilter = filter
                    } label: {
                        HStack(spacing: 4) {
                            Text(filter.rawValue)
                                .font(.system(size: 11, weight: .semibold))
                            Text("\(count)")
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle(selected ? DMColor.accent : (count == 0 ? DMColor.inkFaint : filter.tint))
                        }
                        .padding(.horizontal, DMSpacing.sm + 2)
                        .padding(.vertical, DMSpacing.xs + 1)
                        .foregroundStyle(selected ? DMColor.accent : (count == 0 ? DMColor.inkFaint : DMColor.ink))
                        .background(selected ? DMColor.accentSurface : DMColor.surfaceRaised, in: shape)
                        .overlay(shape.strokeBorder(selected ? DMColor.accent.opacity(0.32) : DMColor.hairline, lineWidth: 1))
                        .contentShape(shape)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    // MARK: Content area

    @ViewBuilder
    private var contentArea: some View {
        if isLoading && !hasLoaded {
            VStack(spacing: DMSpacing.sm + 2) {
                ProgressView()
                Text("Loading launch history…")
                    .font(DMFont.rowLabel)
                    .foregroundStyle(DMColor.inkMuted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if entries.isEmpty {
            VStack(spacing: DMSpacing.sm) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(DMColor.inkFaint)
                Text("No Launch History Yet")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DMColor.ink)
                Text("Launch any Windows game through DirectMetal to see structured session timings, engine choices, sandbox status, and failure diagnostics here.")
                    .font(DMFont.rowLabel)
                    .foregroundStyle(DMColor.inkMuted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filteredEntries.isEmpty {
            VStack(spacing: DMSpacing.sm) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(DMColor.inkFaint)
                Text("No launches match the current filter")
                    .font(DMFont.rowLabel)
                    .foregroundStyle(DMColor.inkMuted)
                if isFiltering {
                    Button("Clear Filters") {
                        searchText = ""
                        statusFilter = .all
                    }
                    .buttonStyle(DMSecondaryButtonStyle())
                    .padding(.top, DMSpacing.xs)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DMSpacing.sm) {
                    ForEach(filteredEntries) { entry in
                        LaunchHistoryRow(entry: entry)
                    }
                }
                .padding(.horizontal, DMSpacing.xl - 4)
                .padding(.bottom, DMSpacing.lg)
            }
        }
    }

    // MARK: Actions

    private func loadHistory() {
        loadGeneration &+= 1
        let gen = loadGeneration
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = LaunchHistoryStore().load()
            DispatchQueue.main.async {
                guard gen == self.loadGeneration else { return }
                self.entries = loaded
                self.hasLoaded = true
                self.isLoading = false
            }
        }
    }

    private func copyMarkdown() {
        let source = isFiltering ? Array(filteredEntries.prefix(50)) : Array(entries.prefix(50))
        let report = LaunchHistoryStore.markdownReport(entries: source)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(report, forType: .string)
        vm.statusMessage = "Copied \(source.count) launch history \(source.count == 1 ? "entry" : "entries") as Markdown."
        withAnimation { copiedMarkdown = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            withAnimation { copiedMarkdown = false }
        }
    }

    private func clearHistory() {
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async {
            LaunchHistoryStore().clear()
            DispatchQueue.main.async {
                self.entries = []
                self.searchText = ""
                self.statusFilter = .all
                self.hasLoaded = true
                self.isLoading = false
                self.vm.statusMessage = "Cleared DirectMetal launch history."
            }
        }
    }
}

// MARK: - History row subview

private struct LaunchHistoryRow: View {
    let entry: LaunchHistoryEntry

    private var engineBadge: (label: String, color: Color) {
        switch entry.activeEngine.lowercased() {
        case "arm64ec-fex":
            return ("ARM64EC+FEX", DMColor.inkMuted)
        case "rosetta2":
            return ("Rosetta 2", DMColor.inkMuted)
        case "not started":
            return ("Not Started", DMColor.inkFaint)
        default:
            return (entry.activeEngine, DMColor.inkMuted)
        }
    }

    private var relativeTimestamp: String {
        guard let date = GameLibraryManager.isoFormatter.date(from: entry.timestampUtc) else {
            return entry.timestampUtc
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private var exitCodeLabel: String {
        if let code = entry.exitCode {
            return "exit \(code)"
        }
        return entry.failure != nil ? "aborted" : "exit —"
    }

    var body: some View {
        let engine = engineBadge
        let redactedPath = LaunchDiagnostics.redactHome(entry.exePath)
        let shape = RoundedRectangle(cornerRadius: DMRadius.md, style: .continuous)

        HStack(alignment: .top, spacing: DMSpacing.md) {
            Image(systemName: entry.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(entry.succeeded ? DMColor.success : DMColor.danger)
                .padding(.top, 1)
                .frame(width: 20, alignment: .center)

            VStack(alignment: .leading, spacing: DMSpacing.xs + 1) {
                HStack(spacing: 6) {
                    Text(entry.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DMColor.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    historyPill(engine.label, color: engine.color)
                        .help("Active engine: \(entry.activeEngine) (requested: \(entry.requestedEngine))")

                    if entry.sandboxed {
                        DMPill(text: "Seatbelt", systemImage: "shield.lefthalf.filled")
                            .help("Executed inside macOS Seatbelt sandbox")
                    }

                    if let cowMs = entry.cowCloneMs {
                        DMPill(text: String(format: "CoW %.2f ms", cowMs), monospaced: true)
                            .help("APFS Copy-on-Write prefix clone time")
                    }

                    if entry.fpsCap > 0 {
                        historyPill("\(entry.fpsCap) FPS", color: DMColor.inkMuted)
                            .help("Frame rate cap active")
                    }

                    if entry.hasActiveUpscale {
                        DMPill(text: entry.upscaleDisplayLabel, tone: .accent)
                            .help("MetalFX upscaling mode: \(entry.upscaleMode)")
                    }
                }

                HStack(spacing: 6) {
                    Label(entry.prefixName, systemImage: "folder")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(DMColor.inkMuted)
                        .lineLimit(1)

                    Text("·")
                        .font(DMFont.rowCaption)
                        .foregroundStyle(DMColor.inkFaint)

                    Text(redactedPath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(DMColor.inkFaint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(redactedPath)
                }

                if let failure = entry.failure?.trimmingCharacters(in: .whitespacesAndNewlines), !failure.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(DMColor.danger)
                            .padding(.top, 1)
                        Text(LaunchDiagnostics.redactHome(failure))
                            .font(DMFont.rowCaption)
                            .foregroundStyle(DMColor.danger)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .padding(.horizontal, DMSpacing.sm)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DMTone.danger.fill, in: RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 3) {
                Text(entry.durationLabel)
                    .font(DMFont.metric)
                    .foregroundStyle(DMColor.ink)

                Text(exitCodeLabel)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(entry.succeeded ? DMColor.inkMuted : DMColor.danger)

                Text(relativeTimestamp)
                    .font(DMFont.rowCaption.monospacedDigit())
                    .foregroundStyle(DMColor.inkFaint)
                    .help(entry.timestampUtc)
            }
            .frame(minWidth: 96, alignment: .trailing)
        }
        .padding(.horizontal, DMSpacing.md)
        .padding(.vertical, DMSpacing.sm + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DMColor.surface, in: shape)
        .overlay(shape.strokeBorder(entry.succeeded ? DMColor.hairline : DMTone.danger.stroke, lineWidth: 1))
    }

    /// Neutral metadata pill whose ink follows `color` (engine / FPS tags stay monochrome).
    private func historyPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(DMFont.pill)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .foregroundStyle(color)
            .background(DMTone.neutral.fill, in: RoundedRectangle(cornerRadius: DMRadius.xs, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DMRadius.xs, style: .continuous)
                    .strokeBorder(DMTone.neutral.stroke, lineWidth: 1)
            )
    }
}

import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// Native macOS 15 SwiftUI Launch Log Triage & Crash Diagnostics Sheet.
// Backed by LaunchLogAnalyzer, supports loading .log/.txt files via NSOpenPanel,
// drag-and-drop (.fileURL and .plainText), collapsible raw log pasting, off-main-thread
// scanning for multi-megabyte logs, KPI summary strip, interactive severity/category/search
// filtering, per-finding sample & remediation copy controls, and full report export.

// MARK: - Launch Log Triage Sheet

struct LaunchLogTriageSheet: View {
    private let initialFilePath: String?
    private let initialLogText: String?
    private let initialTitle: String?

    @Environment(\.dismiss) private var dismiss

    @State private var source: TriageLogSource?
    @State private var analysis: LaunchLogAnalysis?
    @State private var isScanning: Bool = false
    @State private var scanGeneration: Int = 0
    @State private var scanTask: Task<Void, Never>?
    @State private var errorMessage: String?

    @State private var showPastePanel: Bool = false
    @State private var pastedLogText: String = ""
    @State private var isDropTargeted: Bool = false
    @State private var hasLoadedInitial: Bool = false

    @State private var severityFilter: TriageSeverityFilter = .all
    @State private var selectedCategory: LogFindingCategory? = nil
    @State private var searchText: String = ""

    @State private var copiedMarkdown: Bool = false
    @State private var copiedPlainText: Bool = false
    @State private var markdownCopyGeneration: Int = 0
    @State private var plainTextCopyGeneration: Int = 0

    init(
        initialFilePath: String? = nil,
        initialLogText: String? = nil,
        initialTitle: String? = nil
    ) {
        self.initialFilePath = initialFilePath
        self.initialLogText = initialLogText
        self.initialTitle = initialTitle
    }

    // MARK: Derived State

    private var allFindings: [LaunchLogFinding] {
        analysis?.findings ?? []
    }

    private var availableCategories: [LogFindingCategory] {
        let present = Set(allFindings.map(\.category))
        return LogFindingCategory.allCases.filter { present.contains($0) }
    }

    private var categoryAndSearchMatches: [LaunchLogFinding] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return allFindings.filter { finding in
            if let category = selectedCategory, finding.category != category {
                return false
            }
            guard !query.isEmpty else { return true }
            return finding.title.localizedCaseInsensitiveContains(query)
                || finding.sampleLine.localizedCaseInsensitiveContains(query)
                || finding.remediation.localizedCaseInsensitiveContains(query)
                || finding.category.displayName.localizedCaseInsensitiveContains(query)
        }
    }

    private var filteredFindings: [LaunchLogFinding] {
        categoryAndSearchMatches.filter(severityFilter.matches)
    }

    private var isFiltering: Bool {
        severityFilter != .all
            || selectedCategory != nil
            || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var hasLoadedLog: Bool {
        source != nil || analysis != nil || errorMessage != nil || isScanning
    }

    private func severityCount(_ filter: TriageSeverityFilter) -> Int {
        categoryAndSearchMatches.reduce(0) { $0 + (filter.matches($1) ? 1 : 0) }
    }

    private func categoryCount(_ category: LogFindingCategory) -> Int {
        allFindings.reduce(0) { $0 + ($1.category == category ? 1 : 0) }
    }

    // MARK: Body

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar

            VStack(alignment: .leading, spacing: DMSpacing.md) {
                if showPastePanel {
                    pasteLogPanel
                        .padding(.horizontal, DMSpacing.xl - 4)
                        .padding(.top, DMSpacing.lg)
                }

                if let error = errorMessage {
                    errorBanner(error)
                        .padding(.horizontal, DMSpacing.xl - 4)
                        .padding(.top, showPastePanel ? 0 : DMSpacing.lg)
                }

                mainContent
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            footerBar
        }
        .frame(minWidth: 740, idealWidth: 840, minHeight: 540, idealHeight: 620)
        .overlay {
            if isDropTargeted {
                dropHighlightOverlay
            }
        }
        .onDrop(of: [.fileURL, .plainText], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .onAppear {
            loadInitialIfNeeded()
        }
        .onDisappear {
            scanTask?.cancel()
            scanTask = nil
        }
    }

    // MARK: Header & Footer

    private var headerBar: some View {
        DMSheetHeader(
            title: "Launch Log Crash Triage",
            subtitle: source?.displayLabel
                ?? "Open a Wine/DirectMetal .log file, paste log text, or drop a file anywhere in this window.",
            systemImage: "stethoscope"
        ) {
            HStack(spacing: DMSpacing.sm) {
                Button {
                    openLogPanel()
                } label: {
                    Label("Open Log…", systemImage: "folder")
                }
                .controlSize(.small)
                .help("Choose a .log, .txt, or other readable log file to scan")

                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        showPastePanel.toggle()
                    }
                } label: {
                    Label("Paste Log", systemImage: showPastePanel ? "chevron.up" : "doc.on.clipboard")
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .tint(showPastePanel ? DMColor.accent : nil)
                .help(showPastePanel ? "Collapse raw log paste panel" : "Paste raw Wine or DirectMetal log text to scan")

                if hasLoadedLog {
                    Button {
                        clearLoadedLog()
                    } label: {
                        Label("Clear", systemImage: "xmark.circle")
                    }
                    .controlSize(.small)
                    .help("Clear the current log analysis and reset filters")
                }
            }
        }
    }

    private var footerStatusText: String {
        if isScanning { return "Scanning…" }
        guard let analysis else { return "Home paths are redacted in every exported report." }
        let count = analysis.findings.count
        let findings = "\(count.formatted()) finding\(count == 1 ? "" : "s")"
        return "\(findings) · \(analysis.totalLines.formatted()) lines scanned"
    }

    private var footerBar: some View {
        DMSheetFooter {
            Text(footerStatusText)
                .monospacedDigit()
        } trailing: {
            Button("Done") { dismiss() }
                .buttonStyle(DMSecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)

            Button {
                copyPlainTextReport()
            } label: {
                Label(
                    copiedPlainText ? "Copied!" : "Copy Plain Text",
                    systemImage: copiedPlainText ? "checkmark" : "doc.plaintext"
                )
            }
            .buttonStyle(DMSecondaryButtonStyle())
            .disabled(analysis == nil || isScanning)
            .help("Copy a plain-text crash triage report with home paths redacted")

            Button {
                copyMarkdownReport()
            } label: {
                Label(
                    copiedMarkdown ? "Copied!" : "Copy Markdown Report",
                    systemImage: copiedMarkdown ? "checkmark" : "doc.on.doc"
                )
            }
            .buttonStyle(DMPrimaryButtonStyle())
            .disabled(analysis == nil || isScanning)
            .help("Copy a GitHub-issue-ready Markdown crash triage report with home paths redacted")
        }
    }

    // MARK: Paste Panel & Error Banner

    private var pastedLineCountCaption: String? {
        guard !pastedLogText.isEmpty else { return nil }
        let lineCount = pastedLogText.split(
            omittingEmptySubsequences: false,
            whereSeparator: \.isNewline
        ).count
        return "\(lineCount.formatted()) line\(lineCount == 1 ? "" : "s")"
    }

    private var pasteLogPanel: some View {
        DMSection(title: "Raw Log Input", systemImage: "text.alignleft", caption: pastedLineCountCaption) {
            HStack(spacing: DMSpacing.sm) {
                Button {
                    pasteFromClipboard()
                } label: {
                    Label("Paste from Clipboard", systemImage: "doc.on.clipboard")
                }
                .controlSize(.small)
                .help("Replace the editor contents with plain text from the clipboard")

                Button {
                    scanPastedText(pastedLogText, title: nil)
                } label: {
                    Label("Scan Pasted Log", systemImage: "magnifyingglass")
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .tint(DMColor.accent)
                .disabled(pastedLogText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isScanning)
                .help("Analyze the pasted log text for crashes, missing DLLs, and GPU/sandbox issues")
            }
        } content: {
            DMCard(padding: DMSpacing.xs) {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $pastedLogText)
                        .font(.system(.caption, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(DMSpacing.xs + 2)
                        .frame(minHeight: 108, maxHeight: 136)

                    if pastedLogText.isEmpty {
                        Text("Paste Wine, DXVK, Mullion, or DirectMetal launch log output here…")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(DMColor.inkFaint)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: DMSpacing.md - 2) {
            Image(systemName: "exclamationmark.octagon.fill")
                .foregroundStyle(DMColor.danger)
                .font(.callout)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text("Unable to Scan Launch Log")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DMColor.danger)
                Text(message)
                    .font(DMFont.rowLabel)
                    .foregroundStyle(DMColor.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: DMSpacing.sm)

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    errorMessage = nil
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(DMColor.inkMuted)
            .help("Dismiss error banner")
        }
        .padding(.horizontal, DMSpacing.md)
        .padding(.vertical, DMSpacing.md - 2)
        .background(DMTone.danger.fill, in: RoundedRectangle(cornerRadius: DMRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DMRadius.md, style: .continuous)
                .strokeBorder(DMTone.danger.stroke)
        )
    }

    // MARK: Main Content States

    @ViewBuilder
    private var mainContent: some View {
        if isScanning {
            VStack(spacing: DMSpacing.md) {
                ProgressView("Scanning launch log…")
                    .controlSize(.regular)
                if let source {
                    Text(source.displayLabel)
                        .font(.caption.monospaced())
                        .foregroundStyle(DMColor.inkMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 540)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(DMSpacing.xl)
        } else if let currentAnalysis = analysis {
            VStack(alignment: .leading, spacing: DMSpacing.md) {
                LaunchLogOverviewKPIStrip(analysis: currentAnalysis)
                    .padding(.horizontal, DMSpacing.xl - 4)
                    .padding(.top, (showPastePanel || errorMessage != nil) ? 0 : DMSpacing.lg)

                if !currentAnalysis.findings.isEmpty {
                    LaunchLogFilterBar(
                        totalCount: currentAnalysis.findings.count,
                        filteredCount: filteredFindings.count,
                        isFiltering: isFiltering,
                        searchText: $searchText,
                        severityFilter: $severityFilter,
                        severityCount: severityCount,
                        availableCategories: availableCategories,
                        selectedCategory: $selectedCategory,
                        categoryCount: categoryCount,
                        onResetFilters: resetFilters
                    )
                    .padding(.horizontal, DMSpacing.xl - 4)
                }

                findingsListArea(currentAnalysis)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            emptyWelcomeState
        }
    }

    private var emptyWelcomeState: some View {
        VStack(spacing: DMSpacing.lg - 2) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(DMColor.inkFaint)

            VStack(spacing: DMSpacing.xs + 1) {
                Text("Inspect a DirectMetal Launch Log")
                    .font(.system(size: 15, weight: .semibold))
                Text("Drag and drop any Wine, Mullion, or DirectMetal .log file here to classify crashes, missing DLLs, anti-cheat blocks, Seatbelt sandbox denials, GPU OOM, and shader errors.")
                    .font(DMFont.rowLabel)
                    .foregroundStyle(DMColor.inkMuted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
            }

            HStack(spacing: DMSpacing.md - 2) {
                Button {
                    openLogPanel()
                } label: {
                    Label("Open Log…", systemImage: "folder")
                }
                .buttonStyle(DMPrimaryButtonStyle())

                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        showPastePanel = true
                    }
                } label: {
                    Label("Paste Log Text", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(DMSecondaryButtonStyle())
            }
            .padding(.top, DMSpacing.xxs)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(28)
    }

    // MARK: Findings List

    @ViewBuilder
    private func findingsListArea(_ currentAnalysis: LaunchLogAnalysis) -> some View {
        if currentAnalysis.findings.isEmpty {
            VStack(spacing: DMSpacing.md - 2) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(DMColor.success)

                Text("No errors or compatibility warnings detected in this log")
                    .font(.system(size: 15, weight: .semibold))

                Text(currentAnalysis.summary)
                    .font(DMFont.rowLabel)
                    .monospacedDigit()
                    .foregroundStyle(DMColor.inkMuted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(DMSpacing.xl)
        } else if filteredFindings.isEmpty {
            VStack(spacing: DMSpacing.sm) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(DMColor.inkFaint)

                Text("No findings match the current filters")
                    .font(DMFont.rowLabel)
                    .foregroundStyle(DMColor.inkMuted)

                Button("Reset Filters") {
                    resetFilters()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(DMSpacing.xl)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DMSpacing.md - 2) {
                    ForEach(filteredFindings) { finding in
                        LaunchLogFindingCard(finding: finding)
                    }
                }
                .padding(.horizontal, DMSpacing.xl - 4)
                .padding(.bottom, DMSpacing.lg)
            }
        }
    }

    // MARK: Drag-and-Drop Overlay

    private var dropHighlightOverlay: some View {
        RoundedRectangle(cornerRadius: DMRadius.lg, style: .continuous)
            .fill(DMColor.accentSurface)
            .overlay(
                RoundedRectangle(cornerRadius: DMRadius.lg, style: .continuous)
                    .strokeBorder(
                        DMColor.accent,
                        style: StrokeStyle(lineWidth: 2, dash: [8, 5])
                    )
            )
            .overlay(
                Label("Drop Launch Log to Scan", systemImage: "arrow.down.doc.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, DMSpacing.lg)
                    .padding(.vertical, DMSpacing.md - 2)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(DMColor.hairline))
            )
            .padding(DMSpacing.md - 2)
            .allowsHitTesting(false)
    }

    // MARK: Actions

    private func loadInitialIfNeeded() {
        guard !hasLoadedInitial else { return }
        hasLoadedInitial = true

        if let path = initialFilePath?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty {
            scanFile(at: path, title: initialTitle)
        } else if let text = initialLogText, !text.isEmpty {
            pastedLogText = text
            scanPastedText(text, title: initialTitle)
        }
    }

    private func openLogPanel() {
        let panel = NSOpenPanel()
        panel.title = "Open Launch Log"
        panel.message = "Choose a Wine, Mullion, or DirectMetal .log or .txt file to analyze."
        panel.allowedContentTypes = [.log, .plainText, .text, .data]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        scanFile(at: url.path, title: nil)
    }

    private func pasteFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
        pastedLogText = text
    }

    private func clearLoadedLog() {
        scanTask?.cancel()
        scanTask = nil
        scanGeneration &+= 1
        isScanning = false
        source = nil
        analysis = nil
        errorMessage = nil
        pastedLogText = ""
        resetFilters()
    }

    private func resetFilters() {
        severityFilter = .all
        selectedCategory = nil
        searchText = ""
    }

    private func scanFile(at path: String, title: String?) {
        scanTask?.cancel()
        scanGeneration &+= 1
        let generation = scanGeneration
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)

        source = .file(path: trimmedPath, title: title)
        errorMessage = nil
        isScanning = true
        resetFilters()

        scanTask = Task.detached(priority: .userInitiated) {
            do {
                let result = try LaunchLogAnalyzer.analyzeFile(at: trimmedPath)
                await MainActor.run {
                    guard !Task.isCancelled, generation == scanGeneration else { return }
                    analysis = result
                    errorMessage = nil
                    isScanning = false
                    showPastePanel = false
                }
            } catch {
                let localized = error.localizedDescription
                await MainActor.run {
                    guard !Task.isCancelled, generation == scanGeneration else { return }
                    analysis = nil
                    errorMessage = localized
                    isScanning = false
                }
            }
        }
    }

    private func scanPastedText(_ text: String, title: String?) {
        scanTask?.cancel()
        scanGeneration &+= 1
        let generation = scanGeneration

        source = .pasted(title: title)
        errorMessage = nil
        isScanning = true
        resetFilters()

        scanTask = Task.detached(priority: .userInitiated) {
            let result = LaunchLogAnalyzer.analyze(text)
            await MainActor.run {
                guard !Task.isCancelled, generation == scanGeneration else { return }
                analysis = result
                errorMessage = nil
                isScanning = false
                showPastePanel = false
            }
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        if let fileProvider = providers.first(where: { $0.canLoadObject(ofClass: URL.self) }) {
            _ = fileProvider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                let droppedPath = url.path
                Task { @MainActor in
                    scanFile(at: droppedPath, title: nil)
                }
            }
            return true
        }

        if let textProvider = providers.first(where: { $0.canLoadObject(ofClass: String.self) }) {
            _ = textProvider.loadObject(ofClass: String.self) { text, _ in
                guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                Task { @MainActor in
                    pastedLogText = text
                    scanPastedText(text, title: nil)
                }
            }
            return true
        }

        return false
    }

    private func copyMarkdownReport() {
        guard let currentAnalysis = analysis else { return }
        TriageStyle.copyToPasteboard(LaunchLogAnalyzer.formatMarkdown(currentAnalysis))
        markdownCopyGeneration &+= 1
        let generation = markdownCopyGeneration
        withAnimation(.snappy(duration: 0.15)) {
            copiedMarkdown = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard generation == markdownCopyGeneration else { return }
            withAnimation(.snappy(duration: 0.15)) {
                copiedMarkdown = false
            }
        }
    }

    private func copyPlainTextReport() {
        guard let currentAnalysis = analysis else { return }
        TriageStyle.copyToPasteboard(LaunchLogAnalyzer.formatText(currentAnalysis))
        plainTextCopyGeneration &+= 1
        let generation = plainTextCopyGeneration
        withAnimation(.snappy(duration: 0.15)) {
            copiedPlainText = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard generation == plainTextCopyGeneration else { return }
            withAnimation(.snappy(duration: 0.15)) {
                copiedPlainText = false
            }
        }
    }
}

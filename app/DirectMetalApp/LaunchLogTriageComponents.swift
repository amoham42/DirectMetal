import AppKit
import Foundation
import SwiftUI

// Supporting models, styling helpers, and reusable subviews for LaunchLogTriageSheet.

// MARK: - Supporting Models & Styling

enum TriageSeverityFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case error = "Errors"
    case warning = "Warnings"
    case info = "Info"

    var id: String { rawValue }

    var tint: Color {
        self == .all ? DMColor.accent : tone.foreground
    }

    /// Semantic tone for the filter chip's severity dot; "All" carries no status colour.
    var tone: DMTone {
        switch self {
        case .all: return .neutral
        case .error: return .danger
        case .warning: return .warning
        case .info: return .accent
        }
    }

    func matches(_ finding: LaunchLogFinding) -> Bool {
        switch self {
        case .all: return true
        case .error: return finding.severity == .error
        case .warning: return finding.severity == .warning
        case .info: return finding.severity == .info
        }
    }
}

enum TriageLogSource: Equatable {
    case file(path: String, title: String?)
    case pasted(title: String?)

    var icon: String {
        switch self {
        case .file: return "doc.text"
        case .pasted: return "doc.on.clipboard"
        }
    }

    var displayLabel: String {
        switch self {
        case .file(let path, let title):
            let redacted = LaunchDiagnostics.redactHome(path)
            if let title = trimmedNonEmpty(title) {
                return "\(title) · \(redacted)"
            }
            return redacted
        case .pasted(let title):
            if let title = trimmedNonEmpty(title) {
                return "\(title) · Pasted Log"
            }
            return "Pasted Log"
        }
    }

    var filePath: String? {
        if case .file(let path, _) = self {
            return path
        }
        return nil
    }

    private func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

enum TriageStyle {
    static func tint(for severity: LogFindingSeverity) -> Color {
        tone(for: severity).foreground
    }

    static func tone(for severity: LogFindingSeverity) -> DMTone {
        switch severity {
        case .error: return .danger
        case .warning: return .warning
        case .info: return .accent
        }
    }

    static func icon(for severity: LogFindingSeverity) -> String {
        switch severity {
        case .error: return "exclamationmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }

    static func icon(for category: LogFindingCategory) -> String {
        switch category {
        case .antiCheat: return "shield.lefthalf.filled.slash"
        case .missingDLL: return "puzzlepiece.extension"
        case .sandboxDenied: return "lock.shield"
        case .gpuMemory: return "memorychip"
        case .d3d12Alignment: return "square.grid.3x3"
        case .shaderCompile: return "sparkles"
        case .architecture: return "cpu"
        case .crash: return "bolt.trianglebadge.exclamationmark"
        case .general: return "wrench.and.screwdriver"
        }
    }

    static func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

// MARK: - Overview KPI Strip

struct LaunchLogOverviewKPIStrip: View {
    let analysis: LaunchLogAnalysis

    var body: some View {
        let highestTone = TriageStyle.tone(for: analysis.highestSeverity)
        let highestIcon = TriageStyle.icon(for: analysis.highestSeverity)

        DMCard(padding: DMSpacing.md + 2) {
            VStack(alignment: .leading, spacing: DMSpacing.md) {
                HStack(spacing: DMSpacing.sm) {
                    // Highest Severity tile (borderless semantic fill; no box-in-box).
                    HStack(spacing: DMSpacing.sm) {
                        Image(systemName: highestIcon)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(highestTone.foreground)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Highest Severity")
                                .font(DMFont.rowCaption)
                                .foregroundStyle(DMColor.inkMuted)
                                .lineLimit(1)
                            Text(analysis.highestSeverity.displayLabel)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(highestTone.foreground)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, DMSpacing.md - 2)
                    .padding(.vertical, DMSpacing.sm - 1)
                    .background(highestTone.fill, in: RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous))

                    kpiTile(
                        title: "Lines Scanned",
                        value: analysis.totalLines.formatted(),
                        tint: DMColor.ink
                    )

                    kpiTile(
                        title: "Error Lines",
                        value: analysis.errorLineCount.formatted(),
                        tint: analysis.errorLineCount > 0 ? DMColor.danger : DMColor.inkMuted
                    )

                    kpiTile(
                        title: "Warning Lines",
                        value: analysis.warningLineCount.formatted(),
                        tint: analysis.warningLineCount > 0 ? DMColor.warning : DMColor.inkMuted
                    )

                    kpiTile(
                        title: "Findings",
                        value: analysis.findings.count.formatted(),
                        tint: analysis.findings.isEmpty ? DMColor.success : highestTone.foreground
                    )
                }

                DMHairline()

                HStack(alignment: .top, spacing: DMSpacing.sm - 1) {
                    Image(systemName: analysis.findings.isEmpty ? "checkmark.seal.fill" : "text.badge.checkmark")
                        .font(.caption)
                        .foregroundStyle(analysis.findings.isEmpty ? DMColor.success : DMColor.inkFaint)
                        .padding(.top, 2)
                    Text(analysis.summary)
                        .font(DMFont.rowLabel)
                        .monospacedDigit()
                        .foregroundStyle(DMColor.inkMuted)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func kpiTile(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(DMFont.rowCaption)
                .foregroundStyle(DMColor.inkMuted)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DMSpacing.md - 2)
        .padding(.vertical, DMSpacing.sm - 1)
        .background(DMColor.surfaceRaised, in: RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous))
    }
}

// MARK: - Interactive Filtering Bar

struct LaunchLogFilterBar: View {
    let totalCount: Int
    let filteredCount: Int
    let isFiltering: Bool
    @Binding var searchText: String
    @Binding var severityFilter: TriageSeverityFilter
    let severityCount: (TriageSeverityFilter) -> Int
    let availableCategories: [LogFindingCategory]
    @Binding var selectedCategory: LogFindingCategory?
    let categoryCount: (LogFindingCategory) -> Int
    let onResetFilters: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DMSpacing.sm) {
            HStack(spacing: DMSpacing.sm) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(DMColor.inkFaint)
                    .font(.system(size: 12, weight: .medium))

                TextField("Search finding title, sample line, remediation, or category…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(DMFont.rowLabel)

                if isFiltering {
                    Text("\(filteredCount) of \(totalCount)")
                        .font(DMFont.rowCaption.monospacedDigit())
                        .foregroundStyle(DMColor.inkMuted)
                }

                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(DMColor.inkFaint)
                    }
                    .buttonStyle(.plain)
                    .help("Clear search text")
                }
            }
            .padding(.horizontal, DMSpacing.md - 2)
            .padding(.vertical, DMSpacing.xs + 2)
            .background(DMColor.surface, in: RoundedRectangle(cornerRadius: DMRadius.sm + 2, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DMRadius.sm + 2, style: .continuous)
                    .strokeBorder(DMColor.hairline)
            )

            HStack(spacing: DMSpacing.sm) {
                HStack(spacing: DMSpacing.xs + 2) {
                    ForEach(TriageSeverityFilter.allCases) { filter in
                        severityChip(filter)
                    }
                }

                Spacer(minLength: DMSpacing.sm)

                if !availableCategories.isEmpty {
                    HStack(spacing: DMSpacing.xs + 2) {
                        Text("Category")
                            .font(DMFont.rowCaption)
                            .foregroundStyle(DMColor.inkMuted)
                        Picker("Category", selection: $selectedCategory) {
                            Text("All Categories").tag(Optional<LogFindingCategory>.none)
                            Divider()
                            ForEach(availableCategories, id: \.self) { category in
                                Text("\(category.displayName) (\(categoryCount(category)))")
                                    .tag(Optional(category))
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(maxWidth: 220)
                        .help("Filter findings by diagnostic category")
                    }
                }

                if isFiltering {
                    Button("Reset Filters") {
                        onResetFilters()
                    }
                    .buttonStyle(.borderless)
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.accent)
                    .help("Reset severity, category, and search filters")
                }
            }
        }
    }

    /// Severity filter chip: selection uses the single interactive accent; severity is a small semantic dot.
    private func severityChip(_ filter: TriageSeverityFilter) -> some View {
        let count = severityCount(filter)
        let selected = severityFilter == filter
        let shape = RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous)
        return Button {
            severityFilter = filter
        } label: {
            HStack(spacing: DMSpacing.xs + 1) {
                if filter != .all {
                    DMStatusDot(tone: count == 0 ? .neutral : filter.tone, size: 6)
                }
                Text(filter.rawValue)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(selected ? DMColor.accent : (count == 0 ? DMColor.inkFaint : DMColor.ink))
                Text("\(count)")
                    .font(DMFont.pill.monospacedDigit())
                    .foregroundStyle(selected ? DMColor.accent : DMColor.inkMuted)
            }
            .padding(.horizontal, DMSpacing.sm + 1)
            .padding(.vertical, DMSpacing.xs)
            .background(selected ? DMColor.accentSurface : DMColor.surface, in: shape)
            .overlay(shape.strokeBorder(selected ? DMColor.accent.opacity(0.45) : DMColor.hairline, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Finding Card Subview

struct LaunchLogFindingCard: View {
    let finding: LaunchLogFinding

    @State private var copiedLine: Bool = false
    @State private var copiedFix: Bool = false
    @State private var lineCopyGeneration: Int = 0
    @State private var fixCopyGeneration: Int = 0

    private var severityTone: DMTone {
        TriageStyle.tone(for: finding.severity)
    }

    var body: some View {
        DMCard(padding: DMSpacing.md + 2) {
            VStack(alignment: .leading, spacing: DMSpacing.md - 2) {
                cardHeader
                sampleLineBlock
                remediationCallout
            }
        }
        .overlay(alignment: .leading) {
            // Thin semantic severity rail on the leading edge (replaces the tinted full border).
            Rectangle()
                .fill(severityTone.foreground)
                .frame(width: 3)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: DMRadius.md, style: .continuous))
    }

    private var cardHeader: some View {
        VStack(alignment: .leading, spacing: DMSpacing.xs + 2) {
            HStack(alignment: .center, spacing: DMSpacing.xs + 2) {
                DMPill(
                    text: finding.severity.displayLabel,
                    systemImage: TriageStyle.icon(for: finding.severity),
                    tone: severityTone
                )

                DMPill(
                    text: finding.category.displayName,
                    systemImage: TriageStyle.icon(for: finding.category)
                )

                Spacer(minLength: DMSpacing.sm)

                DMPill(text: "×\(finding.occurrences)")
                    .help(
                        finding.occurrences == 1
                            ? "Matched 1 time in this log"
                            : "Matched \(finding.occurrences) times in this log"
                    )
            }

            Text(finding.title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(DMColor.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var sampleLineBlock: some View {
        VStack(alignment: .leading, spacing: DMSpacing.xs + 1) {
            HStack(spacing: DMSpacing.xs + 2) {
                Text("SAMPLE LOG LINE")
                    .font(DMFont.eyebrow)
                    .tracking(0.8)
                    .foregroundStyle(DMColor.inkMuted)
                Spacer(minLength: DMSpacing.sm)
                Button {
                    copySampleLine()
                } label: {
                    Label(
                        copiedLine ? "Copied!" : "Copy Line",
                        systemImage: copiedLine ? "checkmark" : "doc.on.doc"
                    )
                    .font(.caption2.weight(.medium))
                }
                .controlSize(.mini)
                .buttonStyle(.bordered)
                .help("Copy the redacted sample log line to the clipboard")
            }

            Text(finding.sampleLine)
                .font(.caption.monospaced())
                .foregroundStyle(DMColor.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, DMSpacing.sm + 1)
                .padding(.vertical, DMSpacing.sm - 1)
                .background(DMColor.surfaceRaised, in: RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous))
        }
    }

    private var remediationCallout: some View {
        VStack(alignment: .leading, spacing: DMSpacing.xs + 2) {
            HStack(spacing: DMSpacing.xs + 2) {
                Label("DirectMetal Remediation", systemImage: "wrench.and.screwdriver")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DMColor.accent)

                Spacer(minLength: DMSpacing.sm)

                Button {
                    copyRemediation()
                } label: {
                    Label(
                        copiedFix ? "Copied!" : "Copy Fix",
                        systemImage: copiedFix ? "checkmark" : "lightbulb"
                    )
                    .font(.caption2.weight(.medium))
                }
                .controlSize(.mini)
                .buttonStyle(.bordered)
                .help("Copy the remediation guidance to the clipboard")
            }

            Text(finding.remediation)
                .font(DMFont.rowLabel)
                .foregroundStyle(DMColor.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DMSpacing.md - 2)
        .padding(.vertical, DMSpacing.sm)
        .background(DMColor.accentSurface, in: RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous))
    }

    private func copySampleLine() {
        TriageStyle.copyToPasteboard(finding.sampleLine)
        lineCopyGeneration &+= 1
        let generation = lineCopyGeneration
        withAnimation(.snappy(duration: 0.15)) {
            copiedLine = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            guard generation == lineCopyGeneration else { return }
            withAnimation(.snappy(duration: 0.15)) {
                copiedLine = false
            }
        }
    }

    private func copyRemediation() {
        TriageStyle.copyToPasteboard(finding.remediation)
        fixCopyGeneration &+= 1
        let generation = fixCopyGeneration
        withAnimation(.snappy(duration: 0.15)) {
            copiedFix = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            guard generation == fixCopyGeneration else { return }
            withAnimation(.snappy(duration: 0.15)) {
                copiedFix = false
            }
        }
    }
}

import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// Native macOS 15 SwiftUI Library Playtime & Compatibility Report Sheet.
// Renders Table, GitHub-Flavored Markdown, and CSV views powered by LibraryReportExporter.

private enum LibraryReportViewMode: String, CaseIterable, Identifiable {
    case table = "Table"
    case markdown = "Markdown"
    case csv = "CSV"

    var id: String { rawValue }
    var exportFormat: LibraryReportFormat { self == .csv ? .csv : .markdown }
}

// MARK: - Library Report Sheet

struct LibraryReportSheet: View {
    @ObservedObject var vm: DirectMetalViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var history: [LaunchHistoryEntry] = []
    @State private var report: LibraryReport?
    @State private var selectedSort: LibraryReportSort = .mostPlayed
    @State private var viewMode: LibraryReportViewMode = .table
    @State private var hasLoaded = false
    @State private var isLoading = false
    @State private var loadGeneration = 0
    @State private var copiedFormat: LibraryReportFormat?
    @State private var copyGeneration = 0
    @State private var exportError: String?

    init(vm: DirectMetalViewModel) {
        self._vm = ObservedObject(wrappedValue: vm)
    }

    private var activeReport: LibraryReport {
        report ?? LibraryReportExporter.buildReport(library: vm.library, history: history, sort: selectedSort)
    }

    var body: some View {
        let currentReport = activeReport
        VStack(alignment: .leading, spacing: 0) {
            titleBar(currentReport)

            VStack(alignment: .leading, spacing: DMSpacing.md) {
                summaryStrip(currentReport)
                    .padding(.horizontal, DMSpacing.xl - 4)
                    .padding(.top, DMSpacing.lg)

                controlsToolbar
                    .padding(.horizontal, DMSpacing.xl - 4)

                if let errorMessage = exportError {
                    errorBanner(errorMessage)
                        .padding(.horizontal, DMSpacing.xl - 4)
                }

                contentArea(currentReport)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            footerBar(currentReport)
        }
        .frame(minWidth: 720, idealWidth: 820, minHeight: 520, idealHeight: 600)
        .onAppear {
            if !hasLoaded && !isLoading { loadReport() }
        }
        .onChange(of: selectedSort) { _, newSort in rebuildReport(sort: newSort) }
        .onChange(of: vm.library) { _, _ in rebuildReport(sort: selectedSort) }
    }

    // MARK: Title & Footer

    private func titleBar(_ currentReport: LibraryReport) -> some View {
        DMSheetHeader(
            title: "Library Playtime & Compatibility Report",
            subtitle: "Privacy-safe playtime, launch and stability summary of your library",
            systemImage: "doc.text.magnifyingglass"
        ) {
            HStack(spacing: DMSpacing.sm) {
                DMPill(text: "v\(currentReport.appVersion)", monospaced: true)
                Button { loadReport() } label: {
                    if isLoading {
                        HStack(spacing: 5) { ProgressView().controlSize(.mini); Text("Refreshing…") }
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isLoading)
                .help("Reload launch history from disk and rebuild report")
            }
        }
    }

    private func footerBar(_ currentReport: LibraryReport) -> some View {
        let saveFormat = viewMode.exportFormat
        return DMSheetFooter {
            HStack(spacing: DMSpacing.sm) {
                Button { copyReport(currentReport, format: .markdown) } label: {
                    Label(copiedFormat == .markdown ? "Copied!" : "Copy Markdown",
                          systemImage: copiedFormat == .markdown ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(DMSecondaryButtonStyle())
                .disabled(isLoading && !hasLoaded)
                .help("Copy privacy-safe GitHub-Flavored Markdown report")

                Button { copyReport(currentReport, format: .csv) } label: {
                    Label(copiedFormat == .csv ? "Copied!" : "Copy CSV",
                          systemImage: copiedFormat == .csv ? "checkmark" : "tablecells")
                }
                .buttonStyle(DMSecondaryButtonStyle())
                .disabled(isLoading && !hasLoaded)
                .help("Copy RFC 4180 CSV report")
            }
        } trailing: {
            Button { saveReport(currentReport, format: saveFormat) } label: {
                Label("Save File…", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(DMPrimaryButtonStyle())
            .disabled(isLoading && !hasLoaded)
            .help("Save DirectMetal-Library-Report.\(saveFormat.fileExtension)")

            Button("Done") { dismiss() }
                .buttonStyle(DMSecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
        }
    }

    // MARK: KPI Summary Strip & Toolbar

    private func summaryStrip(_ currentReport: LibraryReport) -> some View {
        DMCard(padding: DMSpacing.md) {
            VStack(alignment: .leading, spacing: DMSpacing.sm + 2) {
                HStack(spacing: 0) {
                    kpiMetric("Total Games", "\(currentReport.totalGames)", "gamecontroller.fill", DMColor.inkMuted)
                    kpiDivider
                    kpiMetric("Favorites", "\(currentReport.favoriteCount)", "star.fill", DMColor.inkMuted)
                    kpiDivider
                    kpiMetric("Profiled Games", "\(currentReport.profiledCount)", "checkmark.seal.fill", DMColor.success)
                    kpiDivider
                    kpiMetric("Total Playtime", LaunchHistoryEntry.formatDuration(currentReport.totalPlaySeconds), "clock.fill", DMColor.accent)
                    kpiDivider
                    kpiMetric("Total Launches", "\(currentReport.totalLaunches)", "play.circle.fill", DMColor.inkMuted)
                }

                DMHairline()

                HStack(spacing: 6) {
                    Image(systemName: "lock.shield.fill").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(DMColor.inkFaint)
                    Text("Privacy-Safe: local file paths & custom env secrets omitted")
                        .font(DMFont.rowCaption.weight(.medium))
                        .foregroundStyle(DMColor.inkMuted)
                    Spacer(minLength: DMSpacing.sm)
                    Text(isLoading && !hasLoaded
                         ? "Loading launch history…"
                         : "\(history.count) history \(history.count == 1 ? "entry" : "entries") analyzed")
                        .font(DMFont.rowCaption.monospacedDigit())
                        .foregroundStyle(DMColor.inkFaint)
                }
            }
        }
    }

    private var kpiDivider: some View {
        Rectangle().fill(DMColor.hairline).frame(width: 1, height: 28)
    }

    private func kpiMetric(_ title: String, _ value: String, _ icon: String, _ tint: Color) -> some View {
        HStack(spacing: DMSpacing.sm) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(DMColor.ink)
                    .lineLimit(1)
                Text(title.uppercased())
                    .font(DMFont.eyebrow)
                    .tracking(0.6)
                    .foregroundStyle(DMColor.inkMuted)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DMSpacing.sm)
    }

    private var controlsToolbar: some View {
        HStack(spacing: DMSpacing.md) {
            HStack(spacing: 6) {
                Text("Sort").font(DMFont.rowLabel).foregroundStyle(DMColor.inkMuted)
                Picker("Sort", selection: $selectedSort) {
                    ForEach(LibraryReportSort.allCases, id: \.self) { sort in
                        Text(Self.sortMenuLabel(for: sort)).tag(sort)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 155)
            }

            Spacer(minLength: DMSpacing.md)

            Picker("View Mode", selection: $viewMode) {
                ForEach(LibraryReportViewMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: DMRadius.md, style: .continuous)
        return HStack(spacing: DMSpacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DMColor.danger)
            Text(message).font(DMFont.rowCaption).foregroundStyle(DMColor.danger).lineLimit(2)
            Spacer(minLength: DMSpacing.sm)
            Button { exportError = nil } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(DMColor.inkMuted)
            }
            .buttonStyle(.plain)
            .help("Dismiss error")
        }
        .padding(.horizontal, DMSpacing.sm + 2)
        .padding(.vertical, 6)
        .background(DMTone.danger.fill, in: shape)
        .overlay(shape.strokeBorder(DMTone.danger.stroke, lineWidth: 1))
    }

    // MARK: Content Area

    @ViewBuilder
    private func contentArea(_ currentReport: LibraryReport) -> some View {
        if isLoading && !hasLoaded {
            VStack(spacing: DMSpacing.sm + 2) {
                ProgressView()
                Text("Analyzing library and launch history…").font(DMFont.rowLabel).foregroundStyle(DMColor.inkMuted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch viewMode {
            case .table:
                tableContent(currentReport)
            case .markdown:
                codePreview(
                    text: LibraryReportExporter.formatMarkdown(currentReport),
                    subtitle: "GitHub-Flavored Markdown · \(currentReport.totalGames) \(currentReport.totalGames == 1 ? "game" : "games")"
                )
            case .csv:
                codePreview(
                    text: LibraryReportExporter.formatCSV(currentReport),
                    subtitle: "RFC 4180 CSV · \(currentReport.totalGames) \(currentReport.totalGames == 1 ? "row" : "rows")"
                )
            }
        }
    }

    @ViewBuilder
    private func tableContent(_ currentReport: LibraryReport) -> some View {
        if currentReport.rows.isEmpty {
            VStack(spacing: DMSpacing.sm) {
                Image(systemName: "doc.text.magnifyingglass").font(.system(size: 30, weight: .light)).foregroundStyle(DMColor.inkFaint)
                Text("No Games in Library").font(.system(size: 13, weight: .semibold)).foregroundStyle(DMColor.ink)
                Text("Scan your library or drop a Windows .exe into DirectMetal to generate a playtime and compatibility report.")
                    .font(DMFont.rowLabel).foregroundStyle(DMColor.inkMuted).multilineTextAlignment(.center).frame(maxWidth: 440)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let shape = RoundedRectangle(cornerRadius: DMRadius.md, style: .continuous)
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "star.fill").font(.system(size: 9)).frame(width: 16)
                    Text("Title").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Store").frame(width: 66, alignment: .leading)
                    Text("APIs").frame(width: 92, alignment: .leading)
                    Text("Profile").frame(width: 88, alignment: .leading)
                    Text("Playtime").frame(width: 62, alignment: .trailing)
                    Text("Launches").frame(width: 54, alignment: .trailing)
                    Text("Stability").frame(width: 106, alignment: .trailing)
                }
                .font(DMFont.eyebrow)
                .textCase(.uppercase)
                .foregroundStyle(DMColor.inkMuted)
                .padding(.horizontal, DMSpacing.sm + 2)
                .padding(.vertical, 7)
                .background(DMColor.surfaceRaised)

                DMHairline()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(currentReport.rows.enumerated()), id: \.element.id) { index, row in
                            LibraryReportTableRow(row: row, isAlternate: index % 2 == 1)
                            if index + 1 < currentReport.rows.count { DMHairline().opacity(0.6) }
                        }
                    }
                }
            }
            .background(DMColor.surface)
            .clipShape(shape)
            .overlay(shape.strokeBorder(DMColor.hairline, lineWidth: 1))
            .padding(.horizontal, DMSpacing.xl - 4)
            .padding(.bottom, DMSpacing.lg)
        }
    }

    private func codePreview(text: String, subtitle: String) -> some View {
        let lineCount = max(1, text.split(separator: "\n", omittingEmptySubsequences: false).count - 1)
        let shape = RoundedRectangle(cornerRadius: DMRadius.md, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(subtitle).font(DMFont.rowCaption.weight(.semibold)).foregroundStyle(DMColor.inkMuted)
                Spacer()
                Text("\(lineCount) lines").font(DMFont.rowCaption.monospacedDigit()).foregroundStyle(DMColor.inkFaint)
            }
            .padding(.horizontal, DMSpacing.md)
            .padding(.vertical, 7)
            .background(DMColor.surfaceRaised)
            DMHairline()
            ScrollView([.vertical, .horizontal]) {
                Text(text)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(DMColor.ink)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DMSpacing.md)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(shape)
        .overlay(shape.strokeBorder(DMColor.hairline, lineWidth: 1))
        .padding(.horizontal, DMSpacing.xl - 4)
        .padding(.bottom, DMSpacing.lg)
    }

    // MARK: Actions

    private func loadReport() {
        loadGeneration &+= 1
        let gen = loadGeneration
        let librarySnapshot = vm.library
        let sortSnapshot = selectedSort
        isLoading = true

        DispatchQueue.global(qos: .userInitiated).async {
            let loadedHistory = LaunchHistoryStore().load(limit: LaunchHistoryStore.maxEntries)
            let builtReport = LibraryReportExporter.buildReport(
                library: librarySnapshot, history: loadedHistory, sort: sortSnapshot
            )
            DispatchQueue.main.async {
                guard gen == self.loadGeneration else { return }
                self.history = loadedHistory
                self.report = builtReport
                self.hasLoaded = true
                self.isLoading = false
            }
        }
    }

    private func rebuildReport(sort: LibraryReportSort) {
        report = LibraryReportExporter.buildReport(library: vm.library, history: history, sort: sort)
    }

    private func copyReport(_ currentReport: LibraryReport, format: LibraryReportFormat) {
        let payload = format == .csv
            ? LibraryReportExporter.formatCSV(currentReport)
            : LibraryReportExporter.formatMarkdown(currentReport)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(payload, forType: .string)

        exportError = nil
        vm.statusMessage = "Copied privacy-safe library report (\(currentReport.totalGames) \(currentReport.totalGames == 1 ? "game" : "games")) as \(format.displayLabel)."

        copyGeneration &+= 1
        let gen = copyGeneration
        withAnimation(.easeInOut(duration: 0.15)) { copiedFormat = format }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard gen == copyGeneration else { return }
            withAnimation(.easeInOut(duration: 0.15)) { copiedFormat = nil }
        }
    }

    private func saveReport(_ currentReport: LibraryReport, format: LibraryReportFormat) {
        let panel = NSSavePanel()
        panel.title = "Save Library Report (\(format.displayLabel))"
        panel.message = "Export a privacy-safe \(format.displayLabel) summary of your DirectMetal game library."
        panel.nameFieldStringValue = "DirectMetal-Library-Report.\(format.fileExtension)"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = format == .csv
            ? [.commaSeparatedText]
            : [UTType(filenameExtension: "md") ?? .plainText]

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let writtenURL = try LibraryReportExporter.writeReport(currentReport, format: format, to: url.path)
            exportError = nil
            vm.statusMessage = "Saved library \(format.displayLabel) report (\(currentReport.totalGames) \(currentReport.totalGames == 1 ? "game" : "games")) to \(writtenURL.lastPathComponent)."
        } catch {
            let msg = "Failed to save \(format.displayLabel) report: \(error)"
            exportError = msg
            vm.statusMessage = msg
        }
    }

    private static func sortMenuLabel(for sort: LibraryReportSort) -> String {
        switch sort {
        case .mostPlayed: return "Most Played"
        case .title: return "Title"
        case .recent: return "Recent"
        case .favoritesFirst: return "Favorites First"
        }
    }
}

// MARK: - Table Row Subview

private struct LibraryReportTableRow: View {
    let row: LibraryReportRow
    let isAlternate: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: row.favorite ? "star.fill" : "star")
                .font(.system(size: 11))
                .foregroundStyle(row.favorite ? DMColor.warning : DMColor.inkFaint.opacity(0.6))
                .frame(width: 16)
                .help(row.favorite ? "Favorite game" : "Not favorited")

            Text(row.title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(DMColor.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(titleTooltip)

            storeBadge.frame(width: 66, alignment: .leading)
            apiBadgesView.frame(width: 92, alignment: .leading)
            profileBadgeView.frame(width: 88, alignment: .leading)

            Text(row.playtimeFormatted)
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(row.totalPlaySeconds > 0 ? DMColor.ink : DMColor.inkFaint)
                .lineLimit(1)
                .frame(width: 62, alignment: .trailing)

            Text("\(row.playCount)")
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(row.playCount > 0 ? DMColor.ink : DMColor.inkFaint)
                .lineLimit(1)
                .frame(width: 54, alignment: .trailing)

            stabilityCapsule.frame(width: 106, alignment: .trailing)
        }
        .padding(.horizontal, DMSpacing.sm + 2)
        .padding(.vertical, 7)
        .background(isAlternate ? DMColor.surface : Color.clear)
    }

    private var titleTooltip: String {
        var details = "\(row.title) · \(row.architecture) · \(row.engine) · \(row.perfProfile)"
        if row.fpsCap > 0 { details += " · \(row.fpsCap) FPS" }
        if row.sandboxed { details += " · Seatbelt" }
        return details
    }

    private var storeBadge: some View {
        let info = StorePill.info(row.storeSource)
        let label = info?.label ?? (row.storeSource.lowercased() == "standalone" ? "Standalone" : row.storeSource)
        return DMPill(text: label)
    }

    @ViewBuilder
    private var apiBadgesView: some View {
        let badges = Self.apiBadges(from: row.detectedAPIs)
        if badges.isEmpty {
            Text("—").font(DMFont.rowCaption).foregroundStyle(DMColor.inkFaint)
        } else {
            HStack(spacing: 4) {
                ForEach(Array(badges.prefix(2))) { BadgeView(badge: $0) }
                if badges.count > 2 {
                    Text("+\(badges.count - 2)")
                        .font(DMFont.pill.monospacedDigit())
                        .foregroundStyle(DMColor.inkMuted)
                }
            }
            .help(row.detectedAPIs.joined(separator: ", "))
        }
    }

    @ViewBuilder
    private var profileBadgeView: some View {
        if let profileID = row.profileID {
            HStack(spacing: 3) {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 8.5, weight: .semibold))
                Text(profileID).lineLimit(1).truncationMode(.tail)
            }
            .font(DMFont.pill)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .foregroundStyle(DMTone.neutral.foreground)
            .background(DMTone.neutral.fill, in: RoundedRectangle(cornerRadius: DMRadius.xs, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DMRadius.xs, style: .continuous)
                    .strokeBorder(DMTone.neutral.stroke, lineWidth: 1)
            )
            .help("Community profile: \(profileID)")
        } else {
            Text("—").font(DMFont.rowCaption).foregroundStyle(DMColor.inkFaint)
        }
    }

    private var stabilityCapsule: some View {
        let tooltip = row.successRatePercent.flatMap { $0.isFinite ? $0 : nil }.map { rate in
            "\(row.stabilityTier) (\(String(format: "%.1f%%", min(100.0, max(0.0, rate)))) launch success)"
        } ?? row.stabilityTier
        return DMPill(text: row.stabilityTier, tone: stabilityTone)
            .help(tooltip)
    }

    private var stabilityTone: DMTone {
        switch row.stabilityTier {
        case GameStabilityTier.rockSolid.displayLabel: return .success
        case GameStabilityTier.mostlyStable.displayLabel: return .accent
        case GameStabilityTier.needsAttention.displayLabel:
            if let rate = row.successRatePercent, rate.isFinite, rate < 50.0 { return .danger }
            return .warning
        default: return .neutral
        }
    }

    private static func apiBadges(from apis: [String]) -> [LauncherBadge] {
        var out: [LauncherBadge] = []
        var seen = Set<String>()
        for raw in apis {
            let badge: LauncherBadge = switch raw.uppercased() {
            case "D3D12", "DX12": LauncherBadge(text: "DX12", color: DMColor.inkMuted)
            case "D3D11", "DX11": LauncherBadge(text: "DX11", color: DMColor.inkMuted)
            case "D3D10", "DX10": LauncherBadge(text: "DX10", color: DMColor.inkMuted)
            case "D3D9", "DX9": LauncherBadge(text: "DX9", color: DMColor.inkMuted)
            case "VULKAN": LauncherBadge(text: "Vulkan", color: DMColor.inkMuted)
            case "OPENGL": LauncherBadge(text: "OpenGL", color: DMColor.inkMuted)
            default: LauncherBadge(text: raw, color: DMColor.inkMuted)
            }
            if seen.insert(badge.text).inserted { out.append(badge) }
        }
        return out
    }
}

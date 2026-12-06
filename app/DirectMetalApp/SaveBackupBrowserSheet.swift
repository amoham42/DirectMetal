import AppKit
import Foundation
import SwiftUI

// Native macOS 15 SwiftUI sheet for browsing, SHA-256 verifying, and restoring
// DirectMetal Windows save backup archives (.dmsaves.tar.gz / .tar.gz).

private enum SaveBackupBannerTone: Equatable {
    case success, warning, error
    var color: Color { self == .success ? .green : (self == .warning ? .orange : .red) }
    var icon: String { self == .success ? "checkmark.circle.fill" : (self == .warning ? "exclamationmark.triangle.fill" : "xmark.octagon.fill") }
}

private struct SaveBackupStatusBanner: Equatable { let message: String; let tone: SaveBackupBannerTone }

private enum SaveBackupDisplayFormat {
    static func byteSize(_ bytes: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = Double(bytes), idx = 0
        while v >= 1024.0 && idx < units.count - 1 { v /= 1024.0; idx += 1 }
        return idx == 0 ? "\(bytes) B" : String(format: "%.1f %@", v, units[idx])
    }

    static func fileCount(_ count: Int) -> String {
        "\(NumberFormatter.localizedString(from: NSNumber(value: count), number: .decimal)) file\(count == 1 ? "" : "s")"
    }

    static func timestamp(exportedUtc: String?, modifiedAt: Date?) -> String {
        if let raw = exportedUtc, !raw.isEmpty {
            let f = ISO8601DateFormatter()
            for opts: ISO8601DateFormatter.Options in [[.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime]] {
                f.formatOptions = opts
                if let d = f.date(from: raw) { return d.formatted(date: .abbreviated, time: .shortened) }
            }
        }
        if let mod = modifiedAt { return mod.formatted(date: .abbreviated, time: .shortened) }
        let fallback = exportedUtc?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return fallback.isEmpty ? "Unknown date" : fallback
    }

    static func targetPrefix(for entry: SaveBackupArchiveEntry) -> String {
        let trimmed = entry.prefixName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "default" : trimmed
    }
}

struct SaveBackupBrowserSheet: View {
    @ObservedObject var vm: DirectMetalViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var entries: [SaveBackupArchiveEntry] = []
    @State private var availablePrefixes: Set<String>
    @State private var hasLoaded = false
    @State private var isLoading = false
    @State private var loadGeneration = 0
    @State private var selectedPrefixFilter: String
    @State private var searchText = ""
    @State private var statusBanner: SaveBackupStatusBanner?
    @State private var verificationReports: [String: SaveBackupVerificationReport] = [:]
    @State private var expandedIssueIDs: Set<String> = []
    @State private var busyEntryID: String?
    @State private var busyActionLabel = ""
    @State private var pendingRestore: SaveBackupArchiveEntry?

    init(vm: DirectMetalViewModel, initialPrefixFilter: String? = nil) {
        self._vm = ObservedObject(wrappedValue: vm)
        self._selectedPrefixFilter = State(initialValue: initialPrefixFilter?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        self._availablePrefixes = State(initialValue: Set(vm.prefixes))
    }

    private var isMutating: Bool { busyEntryID != nil }
    private var validCount: Int { entries.filter(\.manifestValid).count }
    private var invalidCount: Int { entries.count - validCount }
    private var totalArchiveBytes: UInt64 { entries.reduce(0) { $0 &+ $1.archiveBytes } }
    private var showSearchField: Bool { entries.count >= 4 }

    private var prefixFilterOptions: [String] {
        var seen: Set<String> = [], names: [String] = []
        for entry in entries {
            guard let raw = entry.prefixName?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { continue }
            if seen.insert(raw.lowercased()).inserted { names.append(raw) }
        }
        if !selectedPrefixFilter.isEmpty, seen.insert(selectedPrefixFilter.lowercased()).inserted { names.append(selectedPrefixFilter) }
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var hasActiveFilters: Bool {
        !selectedPrefixFilter.isEmpty || (showSearchField && !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var filteredEntries: [SaveBackupArchiveEntry] {
        let query = showSearchField ? searchText.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return entries.filter { entry in
            if !selectedPrefixFilter.isEmpty && !matchesPrefix(entry, filter: selectedPrefixFilter) { return false }
            guard !query.isEmpty else { return true }
            return entry.fileName.localizedCaseInsensitiveContains(query)
                || (entry.prefixName?.localizedCaseInsensitiveContains(query) ?? false)
                || (entry.exportedUtc?.localizedCaseInsensitiveContains(query) ?? false)
                || (entry.errorMessage?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar; Divider()
            VStack(alignment: .leading, spacing: 12) {
                summaryStrip.padding(.horizontal, 22).padding(.top, 14)
                if let banner = statusBanner { statusBannerView(banner).padding(.horizontal, 22) }
                contentArea
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider(); footerBar
        }
        .frame(minWidth: 680, idealWidth: 760, minHeight: 480, idealHeight: 560)
        .onAppear { if !hasLoaded && !isLoading { loadBackups() } }
        .alert(
            "Restore Saves to “\(pendingRestore.map(SaveBackupDisplayFormat.targetPrefix(for:)) ?? "default")”?",
            isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }),
            presenting: pendingRestore
        ) { entry in
            Button("Restore Saves", role: .destructive) { restoreEntry(entry) }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            let target = SaveBackupDisplayFormat.targetPrefix(for: entry)
            let files = entry.fileCount.map(SaveBackupDisplayFormat.fileCount) ?? "archived files"
            Text("DirectMetal will SHA-256 verify every file in “\(entry.fileName)” (\(files)) in a staging folder before restoring them into prefix “\(target)”. Matching save files in that prefix will be overwritten.")
        }
    }

    // MARK: Header, summary, banner & footer

    private var headerBar: some View {
        HStack(spacing: 10) {
            Label("Save Backup Archives", systemImage: "archivebox").font(.title2.bold()).lineLimit(1)
            Spacer(minLength: 8)
            if vm.isRunning {
                Label("Game Running", systemImage: "play.circle.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    .padding(.horizontal, 9).padding(.vertical, 3.5)
                    .background(Color.orange.opacity(0.14), in: Capsule())
                    .help("Restore is disabled while a game is running.")
            }
            Button { loadBackups() } label: {
                if isLoading { HStack(spacing: 5) { ProgressView().controlSize(.mini); Text("Refreshing…") } }
                else { Label("Refresh", systemImage: "arrow.clockwise") }
            }
            .controlSize(.small).disabled(isLoading || isMutating)
            .help("Rescan SaveBackups archives and managed prefixes")
            Button { openBackupsFolder() } label: { Label("Open Folder", systemImage: "folder") }
                .controlSize(.small)
                .help("Reveal \(LaunchDiagnostics.redactHome(SaveBackupInspector.defaultBackupsDirectory.path)) in Finder")
        }
        .padding(.horizontal, 22).padding(.vertical, 16)
    }

    private var summaryStrip: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("\(entries.count) archive\(entries.count == 1 ? "" : "s")").font(.title3.bold().monospacedDigit())
                        Text("·").foregroundStyle(.tertiary)
                        Text(SaveBackupDisplayFormat.byteSize(totalArchiveBytes)).font(.callout.weight(.semibold).monospacedDigit())
                    }
                    pill("\(validCount) valid", color: .green)
                    pill("\(invalidCount) invalid", color: invalidCount > 0 ? .red : .secondary)
                    Spacer(minLength: 8)
                    Picker("Prefix", selection: $selectedPrefixFilter) {
                        Text("All Prefixes").tag("")
                        ForEach(prefixFilterOptions, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.menu).controlSize(.small).frame(maxWidth: 190)
                    .help("Filter save backups by Wine prefix")
                }

                if showSearchField {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.callout)
                        TextField("Filter archives by filename, prefix, or timestamp…", text: $searchText)
                            .textFieldStyle(.plain).font(.callout)
                        if !searchText.isEmpty {
                            Text("\(filteredEntries.count) of \(entries.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Button { searchText = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                                .buttonStyle(.plain).help("Clear search")
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.secondary.opacity(0.18)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    private func statusBannerView(_ banner: SaveBackupStatusBanner) -> some View {
        HStack(spacing: 8) {
            Image(systemName: banner.tone.icon).foregroundStyle(banner.tone.color)
            Text(banner.message).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button { statusBanner = nil } label: { Image(systemName: "xmark").font(.caption.weight(.semibold)) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Dismiss status message")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(banner.tone.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(banner.tone.color.opacity(0.3)))
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            Text(LaunchDiagnostics.redactHome(SaveBackupInspector.defaultBackupsDirectory.path))
                .font(.caption.monospaced()).foregroundStyle(.tertiary)
                .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            Spacer(minLength: 12)
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).disabled(isMutating)
        }
        .padding(.horizontal, 22).padding(.vertical, 12)
    }

    // MARK: Content list & archive row

    @ViewBuilder
    private var contentArea: some View {
        if isLoading && !hasLoaded {
            VStack(spacing: 10) {
                ProgressView()
                Text("Scanning save backup archives…").font(.callout).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if entries.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "archivebox").font(.system(size: 34)).foregroundStyle(.tertiary)
                Text("No Save Backup Archives Yet").font(.headline)
                Text("Pre-reset backups created by Backup Saves & Reset and archives exported via Prefix Manager → Backup Saves appear here for SHA-256 verification and restore.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
                Button { openBackupsFolder() } label: { Label("Open SaveBackups Folder", systemImage: "folder") }
                    .controlSize(.small).padding(.top, 4)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filteredEntries.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "line.3.horizontal.decrease.circle").font(.system(size: 30)).foregroundStyle(.tertiary)
                Text("No backup archives match the current filter.").font(.callout).foregroundStyle(.secondary)
                if hasActiveFilters {
                    Button("Clear Filters") { selectedPrefixFilter = ""; searchText = "" }.buttonStyle(.link).font(.callout)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(filteredEntries) { archiveRow($0) }
                }.padding(.horizontal, 22).padding(.bottom, 16)
            }
        }
    }

    private func archiveRow(_ entry: SaveBackupArchiveEntry) -> some View {
        let target = SaveBackupDisplayFormat.targetPrefix(for: entry)
        let targetExists = availablePrefixes.contains(target.replacingOccurrences(of: "/", with: "_"))
        let report = verificationReports[entry.id]
        let isExpanded = expandedIssueIDs.contains(entry.id)
        let restoreDisabled = vm.isRunning || isMutating || !entry.manifestValid || !targetExists
        let restoreHelp = vm.isRunning ? "Quit the running game before restoring saves"
            : (!entry.manifestValid ? "Cannot restore an archive with an invalid manifest"
                : (!targetExists ? "Target prefix “\(target)” does not exist yet"
                    : "SHA-256 verify and restore saves into prefix “\(target)”"))

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: entry.manifestValid ? "archivebox.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 16)).foregroundStyle(entry.manifestValid ? Color.accentColor.opacity(0.9) : Color.red)
                    .frame(width: 20, alignment: .center)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(entry.fileName).font(.callout.monospaced().bold())
                            .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        pill(entry.manifestValid ? "VALID" : "INVALID", color: entry.manifestValid ? .green : .red)
                        if let prefix = entry.prefixName, !prefix.isEmpty { pill(prefix, color: .blue, monospaced: true) }
                        else { pill("Unknown prefix", color: .secondary) }
                        if let report { verificationBadge(report, entryID: entry.id, expanded: isExpanded) }
                    }
                    HStack(spacing: 6) {
                        if let count = entry.fileCount {
                            let payload = entry.totalPayloadBytes.map { " (\(SaveBackupDisplayFormat.byteSize($0)) payload)" } ?? ""
                            Text("\(SaveBackupDisplayFormat.fileCount(count))\(payload)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Text("·").font(.caption).foregroundStyle(.quaternary)
                        }
                        Text("\(SaveBackupDisplayFormat.byteSize(entry.archiveBytes)) archive").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Text("·").font(.caption).foregroundStyle(.quaternary)
                        Text(SaveBackupDisplayFormat.timestamp(exportedUtc: entry.exportedUtc, modifiedAt: entry.modifiedAt))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)

                if busyEntryID == entry.id {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text(busyActionLabel).font(.caption).foregroundStyle(.secondary) }
                        .frame(minWidth: 150, alignment: .trailing)
                } else {
                    HStack(spacing: 6) {
                        Button { verifyEntry(entry) } label: { Label("Verify SHA-256", systemImage: "checkmark.shield") }
                            .controlSize(.small).disabled(isMutating)
                            .help("Extract to temp staging and verify every payload file's SHA-256 digest")
                        Button { pendingRestore = entry } label: { Label("Restore…", systemImage: "arrow.counterclockwise.circle") }
                            .controlSize(.small).disabled(restoreDisabled).help(restoreHelp)
                        Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.archivePath)]) } label: {
                            Image(systemName: "folder")
                        }.controlSize(.small).help("Reveal \(entry.fileName) in Finder")
                    }
                }
            }

            if !entry.manifestValid, let err = entry.errorMessage, !err.isEmpty {
                Text(LaunchDiagnostics.redactHome(err)).font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 32)
            }
            if let report, !report.isValid, isExpanded {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(report.issues.enumerated()), id: \.offset) { idx, issue in
                        Text("\(idx + 1). \(LaunchDiagnostics.redactHome(issue))")
                            .font(.caption.monospaced()).foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.red.opacity(0.22)))
                .padding(.leading, 32)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.secondary.opacity(0.12)))
        .help(LaunchDiagnostics.redactHome(entry.archivePath))
    }

    @ViewBuilder
    private func verificationBadge(_ report: SaveBackupVerificationReport, entryID: String, expanded: Bool) -> some View {
        if report.isValid {
            let total = report.manifest?.fileCount ?? report.verifiedFileCount
            pill("Verified \(report.verifiedFileCount)/\(total) SHA-256", color: .green)
        } else {
            let n = report.issues.count
            Button { if expanded { expandedIssueIDs.remove(entryID) } else { expandedIssueIDs.insert(entryID) } } label: {
                HStack(spacing: 3) {
                    Text("\(n) issue\(n == 1 ? "" : "s")")
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold))
                }
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .padding(.horizontal, 6).padding(.vertical, 1.5)
                .foregroundStyle(.red).background(Color.red.opacity(0.15), in: Capsule())
            }
            .buttonStyle(.plain).help(expanded ? "Hide verification issues" : "Show verification issues")
        }
    }

    private func pill(_ text: String, color: Color, monospaced: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: monospaced ? .semibold : .bold, design: monospaced ? .monospaced : .rounded))
            .padding(.horizontal, 6).padding(.vertical, 1.5)
            .foregroundStyle(color).background(color.opacity(0.15), in: Capsule()).lineLimit(1)
    }

    // MARK: Actions

    private func matchesPrefix(_ entry: SaveBackupArchiveEntry, filter: String) -> Bool {
        if let prefix = entry.prefixName, prefix.localizedCaseInsensitiveCompare(filter) == .orderedSame { return true }
        guard entry.prefixName == nil else { return false }
        let lf = filter.lowercased(), ln = entry.fileName.lowercased()
        return ln.hasPrefix(lf + "-") || ln.hasPrefix(lf + "_") || ln.hasPrefix(lf + ".")
    }

    private func loadBackups() {
        loadGeneration &+= 1
        let gen = loadGeneration, dir = SaveBackupInspector.defaultBackupsDirectory
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = SaveBackupInspector.listBackups(in: dir)
            let prefixes = PrefixManager().listPrefixes()
            DispatchQueue.main.async {
                guard gen == self.loadGeneration else { return }
                self.entries = loaded; self.availablePrefixes = Set(prefixes); self.vm.prefixes = prefixes
                self.hasLoaded = true; self.isLoading = false
                let validIDs = Set(loaded.map(\.id))
                self.verificationReports = self.verificationReports.filter { validIDs.contains($0.key) }
                self.expandedIssueIDs = self.expandedIssueIDs.intersection(validIDs)
                if loaded.count < 4 { self.searchText = "" }
            }
        }
    }

    private func verifyEntry(_ entry: SaveBackupArchiveEntry) {
        guard busyEntryID == nil else { return }
        busyEntryID = entry.id; busyActionLabel = "Verifying SHA-256…"
        let archiveURL = URL(fileURLWithPath: entry.archivePath), entryID = entry.id, fileName = entry.fileName
        DispatchQueue.global(qos: .userInitiated).async {
            let report = SaveBackupInspector.verifyArchive(at: archiveURL, verifyChecksums: true)
            DispatchQueue.main.async {
                self.busyEntryID = nil; self.busyActionLabel = ""; self.verificationReports[entryID] = report
                if report.isValid {
                    self.expandedIssueIDs.remove(entryID)
                    let total = report.manifest?.fileCount ?? report.verifiedFileCount
                    let msg = LaunchDiagnostics.redactHome("Verified \(report.verifiedFileCount)/\(total) SHA-256 file\(total == 1 ? "" : "s") in \(fileName).")
                    self.statusBanner = SaveBackupStatusBanner(message: msg, tone: .success)
                } else {
                    self.expandedIssueIDs.insert(entryID)
                    let n = report.issues.count, first = report.issues.first.map { " — \($0)" } ?? ""
                    let msg = LaunchDiagnostics.redactHome("SHA-256 verification found \(n) issue\(n == 1 ? "" : "s") in \(fileName)\(first)")
                    self.statusBanner = SaveBackupStatusBanner(message: msg, tone: .error)
                }
            }
        }
    }

    private func restoreEntry(_ entry: SaveBackupArchiveEntry) {
        guard !vm.isRunning, busyEntryID == nil else { return }
        let target = SaveBackupDisplayFormat.targetPrefix(for: entry), archivePath = entry.archivePath, fileName = entry.fileName
        busyEntryID = entry.id; busyActionLabel = "Restoring…"
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let res = try SaveBackupManager.importSaves(from: archivePath, into: target)
                let prefixes = PrefixManager().listPrefixes()
                let msg = LaunchDiagnostics.redactHome("Restored \(res.restoredFiles) verified save file\(res.restoredFiles == 1 ? "" : "s") (\(SaveBackupDisplayFormat.byteSize(res.totalBytes))) from \(fileName) into “\(res.prefixName)”.")
                let tone: SaveBackupBannerTone = res.restoredFiles > 0 ? .success : .warning
                DispatchQueue.main.async {
                    self.busyEntryID = nil; self.busyActionLabel = ""
                    self.availablePrefixes = Set(prefixes); self.vm.prefixes = prefixes
                    self.statusBanner = SaveBackupStatusBanner(message: msg, tone: tone); self.vm.statusMessage = msg
                }
            } catch {
                let errText = (error as? SaveBackupError)?.description ?? error.localizedDescription
                let msg = LaunchDiagnostics.redactHome("Restore failed for “\(target)” from \(fileName): \(errText)")
                DispatchQueue.main.async {
                    self.busyEntryID = nil; self.busyActionLabel = ""
                    self.statusBanner = SaveBackupStatusBanner(message: msg, tone: .error); self.vm.statusMessage = msg
                }
            }
        }
    }

    private func openBackupsFolder() {
        let dir = SaveBackupInspector.defaultBackupsDirectory, fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) { try? fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        NSWorkspace.shared.activateFileViewerSelecting([fm.fileExists(atPath: dir.path) ? dir : dir.deletingLastPathComponent()])
    }
}

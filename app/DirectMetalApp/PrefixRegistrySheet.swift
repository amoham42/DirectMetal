import AppKit
import Foundation
import SwiftUI

// Native macOS 15 SwiftUI sheet for read-only inspection of a managed Wine prefix's
// `user.reg` and `system.reg` registry hives via `PrefixRegistryInspector`.

private enum RegistryDisplayFormat {
    static func byteSize(_ bytes: UInt64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kib = Double(bytes) / 1024.0
        if kib < 1024.0 { return String(format: "%.1f KiB", kib) }
        let mib = kib / 1024.0
        if mib < 1024.0 { return String(format: "%.1f MiB", mib) }
        return String(format: "%.2f GiB", mib / 1024.0)
    }

    static func sectionCount(_ count: Int) -> String {
        let formatted = NumberFormatter.localizedString(from: NSNumber(value: count), number: .decimal)
        return "\(formatted) section\(count == 1 ? "" : "s")"
    }

    static func dpiText(_ dpi: Int) -> String {
        "\(dpi) DPI (\(Int((Double(dpi) / 96.0 * 100.0).rounded()))%)"
    }

    static func dllOverridePill(_ rawValue: String) -> (label: String, color: Color) {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return ("Disabled", .red) }
        let normalized = trimmed.lowercased().split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: ",")
        switch normalized {
        case "native", "n": return (trimmed, .blue)
        case "builtin", "b": return (trimmed, .teal)
        case "native,builtin", "builtin,native", "n,b", "b,n": return (trimmed, .indigo)
        default: return (trimmed, .secondary)
        }
    }

    static func isDisabledAudioDriver(_ driver: String?) -> Bool {
        guard let driver else { return false }
        let normalized = driver.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.isEmpty || normalized == "none" || normalized == "disabled"
    }
}

struct PrefixRegistrySheet: View {
    let prefixName: String
    let prefixURL: URL
    let isGameRunning: Bool

    @Environment(\.dismiss) private var dismiss

    @State private var summary: PrefixRegistrySummary?
    @State private var loadError: Error?
    @State private var hasLoaded = false
    @State private var isLoading = false
    @State private var isMutating = false
    @State private var loadGeneration = 0
    @State private var copiedMarkdown = false
    @State private var copyGeneration = 0
    @State private var dllSearchText = ""
    @State private var newDllName = ""
    @State private var newDllMode = "native,builtin"
    @State private var tuneStatusMessage: String?
    @State private var tuneStatusIsError = false

    init(prefixName: String, prefixURL: URL, isGameRunning: Bool = false) {
        self.prefixName = prefixName
        self.prefixURL = prefixURL
        self.isGameRunning = isGameRunning
    }

    init(stat: PrefixManager.PrefixStat, isGameRunning: Bool = false) {
        self.init(
            prefixName: stat.name,
            prefixURL: URL(fileURLWithPath: stat.path, isDirectory: true),
            isGameRunning: isGameRunning
        )
    }

    private var showDLLSearchField: Bool { (summary?.dllOverrides.count ?? 0) >= 6 }

    private var filteredDLLOverrides: [(name: String, mode: String)] {
        guard let summary else { return [] }
        let all = summary.dllOverrides
            .map { (name: $0.key, mode: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let query = dllSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard showDLLSearchField, !query.isEmpty else { return all }
        return all.filter { item in
            item.name.localizedCaseInsensitiveContains(query)
                || item.mode.localizedCaseInsensitiveContains(query)
                || RegistryDisplayFormat.dllOverridePill(item.mode).label.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            Divider()
            contentArea.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footerBar
        }
        .frame(minWidth: 620, idealWidth: 700, minHeight: 460, idealHeight: 540)
        .onAppear { if !hasLoaded && !isLoading { loadRegistry() } }
    }

    // MARK: Header & footer

    private var headerBar: some View {
        HStack(spacing: 10) {
            Label("Wine Registry Inspector", systemImage: "doc.text.magnifyingglass")
                .font(.title3.bold()).lineLimit(1)

            Text(prefixName)
                .font(.caption.monospaced().weight(.semibold)).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 8).padding(.vertical, 2.5)
                .background(Color.secondary.opacity(0.12), in: Capsule())
                .textSelection(.enabled)

            Spacer(minLength: 8)

            HStack(spacing: 7) {
                Button { loadRegistry() } label: {
                    if isLoading {
                        HStack(spacing: 5) { ProgressView().controlSize(.mini); Text("Refreshing…") }
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .controlSize(.small).disabled(isLoading)
                .help("Re-read user.reg and system.reg from disk")

                Button { if let summary { copyMarkdown(summary) } } label: {
                    Label(copiedMarkdown ? "Copied" : "Copy Markdown",
                          systemImage: copiedMarkdown ? "checkmark" : "doc.on.doc")
                }
                .controlSize(.small).disabled(summary == nil)
                .help("Copy a redacted Markdown registry summary to the clipboard")

                Button { revealPrefixInFinder() } label: {
                    Label("Reveal in Finder", systemImage: "folder")
                }
                .controlSize(.small)
                .help("Reveal prefix directory in Finder")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            Text(LaunchDiagnostics.redactHome(prefixURL.path))
                .font(.caption.monospaced()).foregroundStyle(.tertiary)
                .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            Spacer(minLength: 12)
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    // MARK: Content

    @ViewBuilder
    private var contentArea: some View {
        if isLoading && !hasLoaded {
            VStack(spacing: 10) {
                ProgressView()
                Text("Inspecting Wine registry hives…").font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = loadError {
            errorStateView(error)
        } else if let summary {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let msg = tuneStatusMessage { tuneStatusBanner(msg, isError: tuneStatusIsError) }
                    if !summary.warnings.isEmpty { warningsBanner(summary.warnings) }
                    overviewGrid(summary)
                    if summary.hasUserReg { quickTuneCard(summary) }
                    hiveSizesCard(summary)
                    dllOverridesCard(summary)
                }
                .padding(20)
            }
        }
    }

    // MARK: Overview & hive cards

    private func overviewGrid(_ summary: PrefixRegistrySummary) -> some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        let range = PrefixRegistryInspector.standardDPIRange
        let dpiOutOfRange = summary.logPixelsDPI.map { !range.contains($0) } ?? false
        let dpiValue = summary.logPixelsDPI.map(RegistryDisplayFormat.dpiText) ?? "Default (unset)"
        let desktopValue: String = {
            guard let name = summary.virtualDesktopName else { return "Disabled (Windowed/Fullscreen)" }
            return summary.virtualDesktopResolution.map { "\(name) · \($0)" } ?? "\(name) · Resolution unset"
        }()
        let desktopSub = summary.virtualDesktopName == nil
            ? summary.virtualDesktopResolution.map { "Default resolution: \($0)" } : nil
        let audioDisabled = RegistryDisplayFormat.isDisabledAudioDriver(summary.audioDriver)
        let audioValue = summary.audioDriver.map { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Disabled (empty)" : trimmed
        } ?? "Default"

        return LazyVGrid(columns: columns, spacing: 10) {
            metricCard("Windows Version", icon: "desktopcomputer",
                       value: summary.windowsVersion ?? "Not set",
                       monospaced: summary.windowsVersion != nil, muted: summary.windowsVersion == nil)
            metricCard("Retina DPI (LogPixels)", icon: "display", value: dpiValue,
                       subtitle: dpiOutOfRange ? "Outside standard \(range.lowerBound)–\(range.upperBound) DPI range" : nil,
                       monospaced: summary.logPixelsDPI != nil, muted: summary.logPixelsDPI == nil, orange: dpiOutOfRange)
            metricCard("Virtual Desktop", icon: "macwindow.on.rectangle",
                       value: desktopValue, subtitle: desktopSub,
                       monospaced: summary.virtualDesktopName != nil, muted: summary.virtualDesktopName == nil)
            metricCard("Audio Driver", icon: "speaker.wave.2", value: audioValue,
                       subtitle: audioDisabled ? "Audio output disabled in registry" : nil,
                       monospaced: summary.audioDriver != nil && !audioDisabled,
                       muted: summary.audioDriver == nil, orange: audioDisabled)
        }
    }

    private func metricCard(
        _ title: String, icon: String, value: String, subtitle: String? = nil,
        monospaced: Bool = false, muted: Bool = false, orange: Bool = false
    ) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if orange { Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange) }
                    Text(value)
                        .font(monospaced ? .callout.monospaced().weight(.semibold) : .callout.weight(.semibold))
                        .foregroundStyle(orange ? Color.orange : (muted ? Color.secondary : Color.primary))
                        .lineLimit(2).textSelection(.enabled)
                }
                if let subtitle {
                    Text(subtitle).font(.caption2)
                        .foregroundStyle(orange ? Color.orange : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading).padding(.top, 2)
        } label: {
            Label(title, systemImage: icon).font(.caption.weight(.semibold))
                .foregroundStyle(orange ? Color.orange : Color.secondary)
        }
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(orange ? Color.orange.opacity(0.45) : Color.clear))
    }

    private func hiveSizesCard(_ summary: PrefixRegistrySummary) -> some View {
        GroupBox {
            HStack(spacing: 16) {
                hiveStatColumn("user.reg", present: summary.hasUserReg, bytes: summary.userRegBytes, sections: summary.userSectionCount)
                Divider().frame(height: 28)
                hiveStatColumn("system.reg", present: summary.hasSystemReg, bytes: summary.systemRegBytes, sections: summary.systemSectionCount)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2)
        } label: {
            Label("Registry Hive Sizes", systemImage: "internaldrive")
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
    }

    private func hiveStatColumn(_ fileName: String, present: Bool, bytes: UInt64, sections: Int) -> some View {
        HStack(spacing: 7) {
            Text(fileName).font(.callout.monospaced().weight(.semibold))
            if present {
                Text(RegistryDisplayFormat.byteSize(bytes)).font(.callout.monospacedDigit().weight(.medium))
                Text("·").foregroundStyle(.tertiary)
                Text(RegistryDisplayFormat.sectionCount(sections)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                pillBadge("Missing", color: .orange, monospaced: false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Warnings & DLL overrides

    private func warningsBanner(_ warnings: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(warnings.count == 1 ? "Registry Warning" : "Registry Warnings (\(warnings.count))")
                    .font(.callout.weight(.semibold)).foregroundStyle(.orange)
            }
            ForEach(Array(warnings.enumerated()), id: \.offset) { _, warning in
                HStack(alignment: .top, spacing: 6) {
                    Text("•").font(.callout.weight(.semibold)).foregroundStyle(.orange)
                    Text(LaunchDiagnostics.redactHome(warning))
                        .font(.caption).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.orange.opacity(0.3)))
    }

    private func dllOverridesCard(_ summary: PrefixRegistrySummary) -> some View {
        let total = summary.dllOverrides.count
        let visible = filteredDLLOverrides

        return GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                if showDLLSearchField { dllSearchBar(visibleCount: visible.count, totalCount: total) }

                if total == 0 {
                    HStack(spacing: 10) {
                        Image(systemName: "puzzlepiece.extension").font(.title3).foregroundStyle(.tertiary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No DLL overrides configured").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                            Text("Entries under [Software\\Wine\\DllOverrides] will appear here when present.")
                                .font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                } else if visible.isEmpty {
                    HStack(spacing: 8) {
                        Text("No DLL overrides match “\(dllSearchText.trimmingCharacters(in: .whitespacesAndNewlines))”.")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear Filter") { dllSearchText = "" }.buttonStyle(.link).font(.callout)
                    }
                    .padding(.vertical, 4)
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(visible.enumerated()), id: \.element.name) { idx, item in
                            if idx > 0 { Divider() }
                            let pill = RegistryDisplayFormat.dllOverridePill(item.mode)
                            HStack(spacing: 10) {
                                Text(item.name).font(.callout.monospaced())
                                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                                Spacer(minLength: 8)
                                pillBadge(pill.label, color: pill.color, monospaced: true)
                                if summary.hasUserReg {
                                    Button {
                                        applyTune(label: "Removed DLL override \(item.name)") {
                                            _ = try PrefixRegistryTuner.setDllOverride(dll: item.name, mode: nil, in: prefixURL, prefixName: prefixName)
                                        }
                                    } label: {
                                        Image(systemName: "minus.circle")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isGameRunning || isMutating)
                                    .help("Remove “\(item.name)” DLL override from user.reg")
                                }
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
        } label: {
            HStack(spacing: 7) {
                Label("DLL Overrides", systemImage: "puzzlepiece.extension").font(.headline)
                pillBadge("\(total)", color: .secondary, monospaced: true)
            }
        }
    }

    private func dllSearchBar(visibleCount: Int, totalCount: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.caption)
            TextField("Filter DLL overrides by name or mode…", text: $dllSearchText)
                .textFieldStyle(.plain).font(.callout)
            if !dllSearchText.isEmpty {
                Text("\(visibleCount) of \(totalCount)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Button { dllSearchText = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).help("Clear DLL filter")
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.secondary.opacity(0.18)))
    }

    private func pillBadge(_ label: String, color: Color, monospaced: Bool) -> some View {
        Text(label)
            .font(.system(size: 10.5, weight: .semibold, design: monospaced ? .monospaced : .rounded))
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
            .fixedSize()
    }

    // MARK: Error state & actions

    private func errorStateView(_ error: Error) -> some View {
        let title: String = {
            guard let regError = error as? PrefixRegistryError else { return "Unable to Inspect Wine Registry" }
            switch regError {
            case .prefixNotFound: return "Prefix Directory Not Found"
            case .missingRegistryFiles: return "Wine Prefix Not Initialized Yet"
            }
        }()

        return VStack(spacing: 10) {
            Image(systemName: "doc.questionmark").font(.system(size: 34)).foregroundStyle(.tertiary)
            Text(title).font(.headline)
            Text(error.localizedDescription)
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 460).textSelection(.enabled)
            HStack(spacing: 10) {
                Button { loadRegistry() } label: { Label("Retry", systemImage: "arrow.clockwise") }
                if FileManager.default.fileExists(atPath: prefixURL.path) {
                    Button { revealPrefixInFinder() } label: { Label("Reveal in Finder", systemImage: "folder") }
                }
            }
            .padding(.top, 4)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loadRegistry() {
        loadGeneration &+= 1
        let gen = loadGeneration, url = prefixURL, name = prefixName
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try PrefixRegistryInspector.inspect(prefixURL: url, prefixName: name) }
            DispatchQueue.main.async {
                guard gen == self.loadGeneration else { return }
                switch result {
                case .success(let loaded):
                    self.summary = loaded; self.loadError = nil
                    if loaded.dllOverrides.count < 6 { self.dllSearchText = "" }
                case .failure(let error):
                    self.summary = nil; self.loadError = error; self.dllSearchText = ""
                }
                self.hasLoaded = true; self.isLoading = false
            }
        }
    }

    private func copyMarkdown(_ summary: PrefixRegistrySummary) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(PrefixRegistryInspector.formatMarkdown(summary), forType: .string)
        copyGeneration &+= 1
        let gen = copyGeneration
        copiedMarkdown = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            guard gen == self.copyGeneration else { return }
            copiedMarkdown = false
        }
    }

    // MARK: Quick Tune Registry (Zero-Spawn Atomic Edits)

    private func tuneStatusBanner(_ message: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .red : .green)
            Text(LaunchDiagnostics.redactHome(message))
                .font(.caption.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button { tuneStatusMessage = nil } label: {
                Image(systemName: "xmark").font(.caption2).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background((isError ? Color.red : Color.green).opacity(0.11), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder((isError ? Color.red : Color.green).opacity(0.28)))
    }

    private func quickTuneCard(_ summary: PrefixRegistrySummary) -> some View {
        let tuneDisabled = isGameRunning || isMutating
        let dpiPresets: [(dpi: Int, label: String)] = [(96, "96 (1×)"), (144, "144 (1.5×)"), (192, "192 (2×)")]
        let desktopPresets: [(res: String?, label: String)] = [
            (nil, "Off"), ("1280x720", "720p"), ("1920x1080", "1080p"), ("2560x1440", "1440p"),
        ]

        return GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Retina DPI").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
                    ForEach(dpiPresets, id: \.dpi) { preset in
                        let active = summary.logPixelsDPI == preset.dpi
                        Button(preset.label) {
                            applyTune(label: "Set LogPixels DPI to \(preset.dpi) in user.reg") {
                                _ = try PrefixRegistryTuner.setLogPixelsDPI(preset.dpi, in: prefixURL, prefixName: prefixName)
                            }
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                        .tint(active ? .accentColor : nil)
                        .disabled(tuneDisabled)
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    Text("Virtual Desktop").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
                    ForEach(desktopPresets, id: \.label) { preset in
                        let active = (preset.res == nil && summary.virtualDesktopName == nil)
                            || (preset.res != nil && summary.virtualDesktopName != nil && summary.virtualDesktopResolution == preset.res)
                        Button(preset.label) {
                            let label = preset.res.map { "Enabled virtual desktop (\($0))" } ?? "Disabled virtual desktop"
                            applyTune(label: label) {
                                _ = try PrefixRegistryTuner.setVirtualDesktop(resolution: preset.res, in: prefixURL, prefixName: prefixName)
                            }
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                        .tint(active ? .accentColor : nil)
                        .disabled(tuneDisabled)
                    }
                    Spacer()
                }

                Divider()

                HStack(spacing: 8) {
                    Text("Add Override").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
                    TextField("DLL name (e.g. d3d12, nvapi64)", text: $newDllName)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())
                        .disabled(tuneDisabled)
                    Picker("", selection: $newDllMode) {
                        Text("native,builtin").tag("native,builtin")
                        Text("native").tag("native")
                        Text("builtin").tag("builtin")
                        Text("builtin,native").tag("builtin,native")
                        Text("Disabled").tag("")
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 120)
                    .disabled(tuneDisabled)
                    Button("Set") {
                        let dll = newDllName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let mode = newDllMode
                        guard !dll.isEmpty else { return }
                        applyTune(label: "Set DLL override \(dll)=\(mode.isEmpty ? "disabled" : mode)", clearDllInput: true) {
                            _ = try PrefixRegistryTuner.setDllOverride(dll: dll, mode: mode, in: prefixURL, prefixName: prefixName)
                        }
                    }
                    .controlSize(.small)
                    .disabled(tuneDisabled || newDllName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if isGameRunning {
                    Label("Quit the running game before editing user.reg.", systemImage: "info.circle")
                        .font(.caption2).foregroundStyle(.orange)
                }
            }
            .padding(.top, 4)
        } label: {
            HStack(spacing: 6) {
                Label("Quick Tune Registry (Zero-Spawn Atomic)", systemImage: "slider.horizontal.3")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                if isMutating { ProgressView().controlSize(.mini) }
            }
        }
    }

    private func applyTune(label: String, clearDllInput: Bool = false, work: @escaping () throws -> Void) {
        guard !isGameRunning, !isMutating else { return }
        isMutating = true
        tuneStatusMessage = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try work() }
            DispatchQueue.main.async {
                self.isMutating = false
                switch result {
                case .success:
                    if clearDllInput { self.newDllName = "" }
                    self.tuneStatusIsError = false
                    self.tuneStatusMessage = label
                    self.loadRegistry()
                case .failure(let error):
                    self.tuneStatusIsError = true
                    self.tuneStatusMessage = error.localizedDescription
                }
            }
        }
    }

    private func revealPrefixInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([prefixURL])
    }
}

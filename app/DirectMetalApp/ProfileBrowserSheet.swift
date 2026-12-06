import AppKit
import Foundation
import SwiftUI

// Native macOS 15 SwiftUI Community Game Profiles Browser Sheet.
// Displays bundled and user-overlay community game profiles from GameProfileRegistry,
// supports multi-field search, verification status chips, engine filtering, one-click
// preset application to the selected library entry, and quick access to the custom overlay folder.

// MARK: - Supporting types

private enum ProfileStatusFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case verified = "Hardware Verified"
    case presets = "Presets"

    var id: String { rawValue }

    var tint: Color {
        switch self {
        case .all: return DMColor.inkMuted
        case .verified: return DMColor.success
        case .presets: return DMColor.inkMuted
        }
    }

    func matches(_ profile: GameProfile) -> Bool {
        switch self {
        case .all: return true
        case .verified: return profile.isVerified
        case .presets: return !profile.isVerified
        }
    }
}

private enum ProfileDisplayFormat {
    static func perfLabel(_ profile: PerfProfile) -> String {
        switch profile {
        case .balanced: return "Balanced"
        case .ultra: return "Ultra"
        }
    }

    static func perfTint(_ profile: PerfProfile) -> Color {
        perfTone(profile).foreground
    }

    static func perfTone(_ profile: PerfProfile) -> DMTone {
        switch profile {
        case .balanced: return .neutral
        case .ultra: return .accent
        }
    }

    static func dx9Label(_ backend: DX9Backend) -> String? {
        switch backend {
        case .auto: return nil
        case .dxvk: return "DX9: DXVK"
        case .wined3d: return "DX9: WineD3D"
        }
    }

    static func upscaleLabel(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty,
              trimmed != "off" else {
            return nil
        }
        switch trimmed {
        case "quality": return "MetalFX Quality"
        case "balanced": return "MetalFX Balanced"
        case "performance": return "MetalFX Perf"
        case "ultra_performance": return "MetalFX Ultra Perf"
        default: return "MetalFX \(trimmed)"
        }
    }

    static func storeGameID(for store: String, in profile: GameProfile) -> String? {
        switch store.lowercased() {
        case "steam": return profile.steamAppIds.first
        case "gog": return profile.gogGameIds.first
        case "epic": return profile.epicAppNames.first
        default: return nil
        }
    }

    static func verifiedDevices(_ profile: GameProfile) -> String? {
        let devices = profile.verifiedOn.filter { !$0.isEmpty && $0.lowercased() != "preset" }
        guard !devices.isEmpty else { return nil }
        return devices.joined(separator: ", ")
    }
}

// MARK: - Profile Browser Sheet

struct ProfileBrowserSheet: View {
    @ObservedObject var vm: DirectMetalViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var registry: GameProfileRegistry = GameProfileRegistry.shared
    @State private var isLoading: Bool = false
    @State private var loadGeneration: Int = 0
    @State private var searchText: String = ""
    @State private var statusFilter: ProfileStatusFilter = .all
    @State private var selectedEngine: String = ""
    @State private var appliedBannerMessage: String?

    private var profiles: [GameProfile] {
        registry.profiles
    }

    private var verifiedCount: Int {
        profiles.reduce(0) { $0 + ($1.isVerified ? 1 : 0) }
    }

    private var presetCount: Int {
        profiles.count - verifiedCount
    }

    private var availableEngines: [String] {
        let unique = Set(profiles.compactMap { profile -> String? in
            guard let raw = profile.gameEngine?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else {
                return nil
            }
            return raw
        })
        return unique.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var searchAndEngineMatches: [GameProfile] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return profiles.filter { profile in
            if !selectedEngine.isEmpty {
                let engine = profile.gameEngine?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard engine == selectedEngine else { return false }
            }
            guard !query.isEmpty else { return true }
            if profile.title.localizedCaseInsensitiveContains(query) { return true }
            if profile.id.localizedCaseInsensitiveContains(query) { return true }
            if let engine = profile.gameEngine, engine.localizedCaseInsensitiveContains(query) { return true }
            if let notes = profile.notes, notes.localizedCaseInsensitiveContains(query) { return true }
            if profile.stores.contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return true }
            if profile.matchExeNames.contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return true }
            if profile.matchTitles.contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return true }
            return false
        }
    }

    private var filteredProfiles: [GameProfile] {
        searchAndEngineMatches.filter(statusFilter.matches)
    }

    private var isFiltering: Bool {
        statusFilter != .all
            || !selectedEngine.isEmpty
            || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func statusCount(_ filter: ProfileStatusFilter) -> Int {
        searchAndEngineMatches.reduce(0) { $0 + (filter.matches($1) ? 1 : 0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            titleBar

            VStack(alignment: .leading, spacing: DMSpacing.md) {
                summaryHeader
                    .padding(.horizontal, DMSpacing.xl - 4)
                    .padding(.top, DMSpacing.lg)

                if let banner = appliedBannerMessage {
                    appliedBannerView(banner)
                        .padding(.horizontal, DMSpacing.xl - 4)
                }

                searchAndFilterSection
                    .padding(.horizontal, DMSpacing.xl - 4)

                contentArea
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            footerBar
        }
        .frame(minWidth: 700, idealWidth: 780, minHeight: 500, idealHeight: 580)
        .onAppear {
            reloadRegistry()
        }
    }

    // MARK: Title & footer

    private var titleBar: some View {
        DMSheetHeader(
            title: "Community Game Profiles",
            subtitle: "Verified and community presets you can apply to any game in your library",
            systemImage: "books.vertical"
        ) {
            if let selected = vm.selectedEntry {
                HStack(spacing: 4) {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 9, weight: .semibold))
                    Text("Selected: \(selected.title)")
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .font(DMFont.pill)
                .foregroundStyle(DMTone.neutral.foreground)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(DMTone.neutral.fill, in: RoundedRectangle(cornerRadius: DMRadius.xs, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DMRadius.xs, style: .continuous)
                        .strokeBorder(DMTone.neutral.stroke, lineWidth: 1)
                )
                .frame(maxWidth: 260, alignment: .trailing)
                .help("Applying a profile updates settings for \(selected.title)")
            }
        }
    }

    private var footerBar: some View {
        let supportRoot = GameLibraryManager.defaultSupportRoot()
        return DMSheetFooter {
            HStack(spacing: DMSpacing.sm + 2) {
                Button {
                    openCustomOverlayFolder()
                } label: {
                    Label("Open Custom Overlay Folder", systemImage: "folder")
                }
                .buttonStyle(DMSecondaryButtonStyle())
                .help("Reveal \(LaunchDiagnostics.redactHome(supportRoot.path)) in Finder to add or edit game_profiles.json")

                Text(LaunchDiagnostics.redactHome(supportRoot.path))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(DMColor.inkFaint)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        } trailing: {
            Button("Done") { dismiss() }
                .buttonStyle(DMPrimaryButtonStyle())
                .keyboardShortcut(.cancelAction)
        }
    }

    // MARK: Summary header, banner & filters

    private var summaryHeader: some View {
        DMCard(padding: DMSpacing.md + 2) {
            HStack(alignment: .center, spacing: DMSpacing.md + 2) {
                VStack(alignment: .leading, spacing: DMSpacing.xs + 1) {
                    HStack(alignment: .firstTextBaseline, spacing: DMSpacing.sm) {
                        Text("\(profiles.count) profile\(profiles.count == 1 ? "" : "s")")
                            .font(.system(size: 15, weight: .semibold).monospacedDigit())
                            .foregroundStyle(DMColor.ink)

                        Text("·")
                            .foregroundStyle(DMColor.inkFaint)

                        Label("\(verifiedCount) hardware verified", systemImage: "checkmark.seal.fill")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(DMColor.success)

                        Text("·")
                            .foregroundStyle(DMColor.inkFaint)

                        Label("\(presetCount) community preset\(presetCount == 1 ? "" : "s")", systemImage: "sparkles")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(DMColor.inkMuted)
                    }

                    HStack(spacing: 6) {
                        Text("Source:")
                            .foregroundStyle(DMColor.inkFaint)
                        Text(LaunchDiagnostics.redactHome(registry.source))
                            .foregroundStyle(DMColor.inkMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                    .font(.system(size: 11, design: .monospaced))

                    if let overlay = registry.userOverlay {
                        HStack(spacing: 6) {
                            Text("User overlay:")
                                .foregroundStyle(DMColor.inkFaint)
                            Text(LaunchDiagnostics.redactHome(overlay))
                                .foregroundStyle(DMColor.ink)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                        .font(.system(size: 11, design: .monospaced))
                    }
                }

                Spacer(minLength: DMSpacing.sm)

                Button {
                    let report = vm.syncLibraryProfiles(registry: registry, overwriteCustomized: false)
                    if report.appliedCount > 0 {
                        appliedBannerMessage = "Applied \(report.appliedCount) community preset\(report.appliedCount == 1 ? "" : "s") across your library (\(report.skippedCustomizedCount) customized preserved)."
                    } else if report.skippedCustomizedCount > 0 {
                        appliedBannerMessage = "All \(report.alreadyMatchedCount) matched games already synced (\(report.skippedCustomizedCount) customized preserved)."
                    } else {
                        appliedBannerMessage = "No new community presets to apply (\(report.alreadyMatchedCount) already matched, \(report.unmatchedCount) unmatched)."
                    }
                } label: {
                    Label("Sync Library", systemImage: "arrow.triangle.2.circlepath")
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .tint(DMColor.accent)
                .disabled(isLoading || vm.library.isEmpty)
                .help("Apply newly matched community profiles across your library without overwriting customized games")

                Button {
                    reloadRegistry()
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
                .controlSize(.small)
                .buttonStyle(.bordered)
                .disabled(isLoading)
                .help("Reload bundled and user-overlay game profiles from disk")
            }
        }
    }

    private func appliedBannerView(_ message: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: DMRadius.md, style: .continuous)
        return HStack(spacing: DMSpacing.sm) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(DMColor.success)
            Text(message)
                .font(DMFont.rowLabel)
                .foregroundStyle(DMColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: DMSpacing.sm)
            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    appliedBannerMessage = nil
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(DMColor.inkMuted)
            .help("Dismiss status message")
        }
        .padding(.horizontal, DMSpacing.md)
        .padding(.vertical, DMSpacing.sm)
        .background(DMTone.success.fill, in: shape)
        .overlay(shape.strokeBorder(DMTone.success.stroke, lineWidth: 1))
    }

    private var searchAndFilterSection: some View {
        VStack(alignment: .leading, spacing: DMSpacing.sm + 2) {
            HStack(spacing: DMSpacing.sm) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(DMColor.inkMuted)
                    .font(.system(size: 12, weight: .medium))
                TextField("Search title, ID, engine, notes, storefront, or .exe…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(DMFont.rowLabel)
                if isFiltering {
                    Text("\(filteredProfiles.count) of \(profiles.count)")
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

            HStack(spacing: DMSpacing.sm) {
                HStack(spacing: 6) {
                    ForEach(ProfileStatusFilter.allCases) { filter in
                        let count = statusCount(filter)
                        let selected = statusFilter == filter
                        let tone: DMTone = selected ? .accent : .neutral
                        let shape = Capsule(style: .continuous)
                        Button {
                            statusFilter = filter
                        } label: {
                            HStack(spacing: 4) {
                                Text(filter.rawValue)
                                    .font(.system(size: 11, weight: .semibold))
                                Text("\(count)")
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                                    .foregroundStyle(selected ? DMColor.accent : filter.tint)
                            }
                            .padding(.horizontal, DMSpacing.sm + 2)
                            .padding(.vertical, DMSpacing.xs + 1)
                            .foregroundStyle(selected ? DMColor.accent : (count == 0 ? DMColor.inkFaint : DMColor.ink))
                            .background(tone.fill, in: shape)
                            .overlay(shape.strokeBorder(selected ? DMColor.accent.opacity(0.32) : DMColor.hairline, lineWidth: 1))
                            .contentShape(shape)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }

                Spacer(minLength: DMSpacing.sm)

                if !availableEngines.isEmpty {
                    HStack(spacing: 6) {
                        Text("Engine")
                            .font(DMFont.rowCaption)
                            .foregroundStyle(DMColor.inkMuted)
                        Picker("Engine", selection: $selectedEngine) {
                            Text("All Engines").tag("")
                            Divider()
                            ForEach(availableEngines, id: \.self) { engine in
                                Text(engine).tag(engine)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(maxWidth: 200)
                        .help("Filter profiles by game engine")
                    }
                }

                if isFiltering {
                    Button("Clear") {
                        clearFilters()
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .tint(DMColor.accent)
                    .font(DMFont.rowCaption)
                    .help("Reset search, status, and engine filters")
                }
            }
        }
    }

    // MARK: Content list

    @ViewBuilder
    private var contentArea: some View {
        if profiles.isEmpty {
            VStack(spacing: DMSpacing.sm) {
                Image(systemName: "books.vertical")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(DMColor.inkFaint)
                Text("No Community Profiles Loaded")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DMColor.ink)
                Text("DirectMetal could not find any valid profiles in the bundled catalog or your custom overlay file.")
                    .font(DMFont.rowLabel)
                    .foregroundStyle(DMColor.inkMuted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filteredProfiles.isEmpty {
            VStack(spacing: DMSpacing.sm) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(DMColor.inkFaint)
                Text("No profiles match the current filter")
                    .font(DMFont.rowLabel)
                    .foregroundStyle(DMColor.inkMuted)
                if isFiltering {
                    Button("Clear Filters") {
                        clearFilters()
                    }
                    .buttonStyle(DMSecondaryButtonStyle())
                    .padding(.top, DMSpacing.xs)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let selected = vm.selectedEntry
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DMSpacing.sm + 2) {
                    ForEach(filteredProfiles) { profile in
                        ProfileBrowserCard(
                            profile: profile,
                            selectedEntry: selected,
                            isActiveOnSelected: selected?.profileID == profile.id,
                            onApply: {
                                guard let target = vm.selectedEntry else { return }
                                apply(profile, to: target)
                            }
                        )
                    }
                }
                .padding(.horizontal, DMSpacing.xl - 4)
                .padding(.bottom, DMSpacing.lg)
            }
        }
    }

    // MARK: Actions

    private func reloadRegistry() {
        loadGeneration &+= 1
        let gen = loadGeneration
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = GameProfileRegistry.load()
            DispatchQueue.main.async {
                guard gen == self.loadGeneration else { return }
                self.registry = loaded
                if !self.selectedEngine.isEmpty && !self.availableEngines.contains(self.selectedEngine) {
                    self.selectedEngine = ""
                }
                self.isLoading = false
            }
        }
    }

    private func apply(_ profile: GameProfile, to entry: GameLibraryEntry) {
        vm.update(entry.id) { $0.apply(gameProfile: profile) }
        let message = "Applied \(profile.title) preset to \(entry.title)."
        vm.statusMessage = message
        withAnimation(.snappy(duration: 0.2)) {
            appliedBannerMessage = message
        }
    }

    private func clearFilters() {
        searchText = ""
        statusFilter = .all
        selectedEngine = ""
    }

    private func openCustomOverlayFolder() {
        let supportRoot = GameLibraryManager.defaultSupportRoot()
        let fm = FileManager.default
        try? fm.createDirectory(at: supportRoot, withIntermediateDirectories: true)
        let overlayFile = supportRoot.appendingPathComponent(GameProfileRegistry.fileName)
        if fm.fileExists(atPath: overlayFile.path) {
            NSWorkspace.shared.activateFileViewerSelecting([overlayFile])
        } else {
            NSWorkspace.shared.open(supportRoot)
        }
    }
}

// MARK: - Profile card subview

private struct ProfileBrowserCard: View {
    let profile: GameProfile
    let selectedEntry: GameLibraryEntry?
    let isActiveOnSelected: Bool
    let onApply: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DMRadius.md, style: .continuous)
        VStack(alignment: .leading, spacing: DMSpacing.sm) {
            headerRow
            settingsChipsRow
            if let notes = profile.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
                Text(notes)
                    .font(DMFont.rowLabel)
                    .foregroundStyle(DMColor.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            metadataRow
        }
        .padding(DMSpacing.md + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isActiveOnSelected ? DMColor.accentSurface : DMColor.surface, in: shape)
        .overlay(shape.strokeBorder(isActiveOnSelected ? DMColor.accent.opacity(0.35) : DMColor.hairline, lineWidth: 1))
    }

    private var headerRow: some View {
        HStack(alignment: .center, spacing: DMSpacing.sm) {
            VStack(alignment: .leading, spacing: DMSpacing.xs + 1) {
                HStack(alignment: .center, spacing: 6) {
                    Text(profile.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DMColor.ink)
                        .lineLimit(1)

                    if profile.isVerified {
                        DMPill(text: "Verified", systemImage: "checkmark.seal.fill", tone: .success)
                            .help(profile.verificationLabel)
                    } else {
                        DMPill(text: "Preset", systemImage: "sparkles")
                            .help(profile.verificationLabel)
                    }

                    if isActiveOnSelected {
                        DMPill(text: "Active", tone: .accent)
                            .help("Currently applied to \(selectedEntry?.title ?? "selected game")")
                    }
                }

                HStack(spacing: 6) {
                    if let engine = profile.gameEngine?.trimmingCharacters(in: .whitespacesAndNewlines), !engine.isEmpty {
                        DMPill(text: engine)
                    }

                    ForEach(profile.stores, id: \.self) { store in
                        StorePill(
                            source: store,
                            gameID: ProfileDisplayFormat.storeGameID(for: store, in: profile)
                        )
                    }

                    if profile.status?.lowercased() == "needs-steam-login" {
                        DMPill(text: "Steam Login", systemImage: "person.badge.key", tone: .warning)
                    }
                }
            }

            Spacer(minLength: DMSpacing.sm)

            if let selected = selectedEntry {
                Button(action: onApply) {
                    Label {
                        Text("Apply to \(selected.title)")
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } icon: {
                        Image(systemName: isActiveOnSelected ? "arrow.clockwise.circle" : "wand.and.stars")
                    }
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .tint(DMColor.accent)
                .frame(maxWidth: 230, alignment: .trailing)
                .help("Apply \(profile.title) settings to \(selected.title)")
            }
        }
    }

    private var settingsChipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if let perf = profile.perfProfile {
                    ProfileSettingChip(
                        icon: perf == .ultra ? "bolt.fill" : "gauge.medium",
                        text: ProfileDisplayFormat.perfLabel(perf),
                        tone: ProfileDisplayFormat.perfTone(perf)
                    )
                }

                if let dx9 = profile.dx9Backend, let dx9Text = ProfileDisplayFormat.dx9Label(dx9) {
                    ProfileSettingChip(icon: "cpu", text: dx9Text, tone: .neutral)
                }

                if let upscaleText = ProfileDisplayFormat.upscaleLabel(profile.upscaleMode) {
                    ProfileSettingChip(icon: "sparkles.rectangle.stack", text: upscaleText, tone: .accent)
                }

                if profile.retinaMode == true {
                    ProfileSettingChip(icon: "display", text: "Retina", tone: .neutral)
                }

                if profile.enableSandbox == true {
                    ProfileSettingChip(icon: "lock.shield.fill", text: "Sandbox", tone: .success)
                }

                if profile.enableHUD == true {
                    ProfileSettingChip(icon: "chart.bar.xaxis", text: "Metal HUD", tone: .neutral)
                }
            }
            .padding(.vertical, 1)
        }
    }

    private var metadataRow: some View {
        HStack(spacing: DMSpacing.sm + 2) {
            Text(profile.id)
                .textSelection(.enabled)

            if let devices = ProfileDisplayFormat.verifiedDevices(profile) {
                Text("·")
                Label(devices, systemImage: "desktopcomputer")
                    .foregroundStyle(DMColor.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            if !profile.matchExeNames.isEmpty {
                Text("·")
                Label(profile.matchExeNames.joined(separator: ", "), systemImage: "terminal")
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .font(.system(size: 10.5, design: .monospaced))
        .foregroundStyle(DMColor.inkFaint)
    }
}

private struct ProfileSettingChip: View {
    let icon: String
    let text: String
    let tone: DMTone

    var body: some View {
        DMPill(text: text, systemImage: icon, tone: tone)
    }
}

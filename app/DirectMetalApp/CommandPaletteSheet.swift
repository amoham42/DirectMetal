import AppKit
import Foundation
import SwiftUI

// Native macOS 15 SwiftUI Quick-Launch Command Palette (⌘K).
// Pure fuzzy/word-boundary matcher lives in CommandPaletteMatcher.swift.

// MARK: - Palette item model

private struct PaletteQuickAction: Identifiable {
    enum Kind {
        case scanLibrary
        case addExeOrFolder
        case systemHealth
        case prefixManager
        case launchHistory
        case profileBrowser
        case hudCustomizer
        case logTriage
        case controllers
        case checkUpdates
        case posterGallery
        case detailInspector
        case exportBackup
        case importBackup
        case exportSupportBundle
        case libraryReport
        case collectionsManager
        case saveBackups
    }

    let id: String
    let kind: Kind
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    let shortcutHint: String?
    let keywords: [String]
    /// True when the action presents a modal sheet or NSOpenPanel/NSSavePanel after dismissal.
    let presentsModal: Bool

    static let all: [PaletteQuickAction] = [
        PaletteQuickAction(
            id: "action.scan-library",
            kind: .scanLibrary,
            title: "Scan Game Library",
            subtitle: "Discover games in prefixes, Steam libraries & folders",
            systemImage: "arrow.clockwise",
            tint: DMColor.inkMuted,
            shortcutHint: "⌘R",
            keywords: ["scan", "refresh", "rescan", "discover", "steam", "gog", "epic", "library"],
            presentsModal: false
        ),
        PaletteQuickAction(
            id: "action.add-exe",
            kind: .addExeOrFolder,
            title: "Add Windows .exe or Folder…",
            subtitle: "Import a Windows executable or scan a game directory",
            systemImage: "plus.circle",
            tint: DMColor.inkMuted,
            shortcutHint: "⌘O",
            keywords: ["add", "exe", "folder", "import", "install", "open", "windows", "game"],
            presentsModal: true
        ),
        PaletteQuickAction(
            id: "action.system-health",
            kind: .systemHealth,
            title: "System Health, Cache & Benchmark…",
            subtitle: "Diagnostics, shader cache maintenance & Metal GPU benchmark",
            systemImage: "stethoscope",
            tint: DMColor.inkMuted,
            shortcutHint: "⌘D",
            keywords: ["health", "diagnostics", "doctor", "shader", "cache", "benchmark", "gpu", "metal"],
            presentsModal: true
        ),
        PaletteQuickAction(
            id: "action.prefix-manager",
            kind: .prefixManager,
            title: "APFS Prefixes & Storage…",
            subtitle: "Inspect, reset, or delete Copy-on-Write Wine prefixes",
            systemImage: "externaldrive.badge.timemachine",
            tint: DMColor.inkMuted,
            shortcutHint: "⇧⌘P",
            keywords: ["apfs", "prefix", "prefixes", "storage", "wine", "cow", "disk", "reset"],
            presentsModal: true
        ),
        PaletteQuickAction(
            id: "action.controllers",
            kind: .controllers,
            title: "Controller Remapping & Deadzones…",
            subtitle: "Remap buttons, tune stick deadzones, haptics & live input tester",
            systemImage: "gamecontroller",
            tint: DMColor.inkMuted,
            shortcutHint: "⌘,",
            keywords: ["controller", "gamepad", "remap", "deadzone", "xbox", "dualsense", "haptics", "input"],
            presentsModal: true
        ),
        PaletteQuickAction(
            id: "action.launch-history",
            kind: .launchHistory,
            title: "Launch History…",
            subtitle: "Review recent game sessions, exit codes, durations & copy reports",
            systemImage: "clock.arrow.circlepath",
            tint: DMColor.inkMuted,
            shortcutHint: "⇧⌘H",
            keywords: ["history", "launches", "log", "sessions", "recent", "exit", "crash"],
            presentsModal: true
        ),
        PaletteQuickAction(
            id: "action.profile-browser",
            kind: .profileBrowser,
            title: "Community Game Profiles…",
            subtitle: "Browse 100+ verified & community presets and apply to the selected game",
            systemImage: "sparkles.rectangle.stack",
            tint: DMColor.inkMuted,
            shortcutHint: "⇧⌘B",
            keywords: ["profiles", "presets", "community", "games", "settings", "database", "apply"],
            presentsModal: true
        ),
        PaletteQuickAction(
            id: "action.hud-customizer",
            kind: .hudCustomizer,
            title: "Customize Metal Performance HUD…",
            subtitle: "Configure FPS overlay layout, corner alignment, scale & opacity",
            systemImage: "gauge.with.dots.needle.67percent",
            tint: DMColor.inkMuted,
            shortcutHint: "⇧⌘M",
            keywords: ["hud", "metal", "fps", "overlay", "graph", "alignment", "scale", "opacity", "telemetry"],
            presentsModal: true
        ),
        PaletteQuickAction(
            id: "action.log-triage",
            kind: .logTriage,
            title: "Diagnose Launch Log…",
            subtitle: "Scan a Wine/DirectX/Metal log file or pasted crash output for fixes",
            systemImage: "stethoscope",
            tint: DMColor.inkMuted,
            shortcutHint: "⇧⌘L",
            keywords: ["log", "crash", "triage", "diagnose", "error", "dll", "anticheat", "wine", "debug"],
            presentsModal: true
        ),
        PaletteQuickAction(
            id: "action.updates",
            kind: .checkUpdates,
            title: "Check for Updates…",
            subtitle: "Check DirectMetal app & MetalSharp-Wine runtime releases",
            systemImage: "arrow.down.circle",
            tint: DMColor.inkMuted,
            shortcutHint: "⌘U",
            keywords: ["update", "updates", "upgrade", "release", "runtime", "version", "github"],
            presentsModal: true
        ),
        PaletteQuickAction(
            id: "action.poster-gallery",
            kind: .posterGallery,
            title: "Switch to Poster Gallery",
            subtitle: "Browse your game library in the visual poster grid",
            systemImage: "square.grid.2x2",
            tint: DMColor.inkMuted,
            shortcutHint: "⌘2",
            keywords: ["gallery", "poster", "grid", "covers", "artwork", "view"],
            presentsModal: false
        ),
        PaletteQuickAction(
            id: "action.detail-inspector",
            kind: .detailInspector,
            title: "Switch to Detail Inspector",
            subtitle: "Inspect per-game settings, engine options & launch diagnostics",
            systemImage: "sidebar.left",
            tint: DMColor.inkMuted,
            shortcutHint: "⌘1",
            keywords: ["detail", "inspector", "sidebar", "settings", "list", "view"],
            presentsModal: false
        ),
        PaletteQuickAction(
            id: "action.export-backup",
            kind: .exportBackup,
            title: "Export Library Backup…",
            subtitle: "Save a portable JSON snapshot of games & controller profiles",
            systemImage: "square.and.arrow.up",
            tint: DMColor.inkMuted,
            shortcutHint: nil,
            keywords: ["export", "backup", "json", "save", "snapshot", "settings"],
            presentsModal: true
        ),
        PaletteQuickAction(
            id: "action.import-backup",
            kind: .importBackup,
            title: "Import Library Backup…",
            subtitle: "Restore games & controller profiles from a JSON backup",
            systemImage: "square.and.arrow.down",
            tint: DMColor.inkMuted,
            shortcutHint: nil,
            keywords: ["import", "backup", "restore", "json", "load", "settings"],
            presentsModal: true
        ),
        PaletteQuickAction(
            id: "action.support-bundle",
            kind: .exportSupportBundle,
            title: "Export Diagnostics Support Bundle…",
            subtitle: "Create a privacy-redacted .tar.gz archive for GitHub bug reports",
            systemImage: "doc.zipper",
            tint: DMColor.inkMuted,
            shortcutHint: nil,
            keywords: ["support", "bundle", "diagnostics", "bug", "report", "logs", "export", "redact"],
            presentsModal: true
        ),
        PaletteQuickAction(
            id: "action.library-report",
            kind: .libraryReport,
            title: "Library Playtime & Stability Report…",
            subtitle: "Preview and export privacy-safe Markdown or CSV playtime & stability tables",
            systemImage: "tablecells",
            tint: DMColor.inkMuted,
            shortcutHint: nil,
            keywords: ["report", "csv", "markdown", "playtime", "stability", "export", "table", "stats"],
            presentsModal: true
        ),
        PaletteQuickAction(
            id: "action.collections-manager",
            kind: .collectionsManager,
            title: "Manage Game Collections…",
            subtitle: "Create, rename, and organize games into custom named collections & tags",
            systemImage: "folder.badge.plus",
            tint: DMColor.inkMuted,
            shortcutHint: "⇧⌘C",
            keywords: ["collections", "tags", "folders", "organize", "groups", "backlog", "rpg"],
            presentsModal: true
        ),
        PaletteQuickAction(
            id: "action.save-backups",
            kind: .saveBackups,
            title: "Browse Save Backup Archives…",
            subtitle: "Inspect, SHA-256 verify, and restore saved Windows game data (.dmsaves.tar.gz)",
            systemImage: "externaldrive.badge.checkmark",
            tint: DMColor.inkMuted,
            shortcutHint: nil,
            keywords: ["saves", "backup", "restore", "archive", "sha256", "verify", "dmsaves", "prefix"],
            presentsModal: true
        ),
    ]
}

private enum PaletteItem: Identifiable {
    case game(GameLibraryEntry)
    case action(PaletteQuickAction)

    var id: String {
        switch self {
        case .game(let entry): return "game.\(entry.id)"
        case .action(let action): return action.id
        }
    }

    var isGame: Bool {
        if case .game = self { return true }
        return false
    }
}

private struct ScoredPaletteItem: Identifiable {
    let item: PaletteItem
    let score: Int
    let order: Int

    var id: String { item.id }
}

// MARK: - Command palette sheet

struct CommandPaletteSheet: View {
    @ObservedObject var vm: DirectMetalViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var query: String = ""
    @State private var selectedItemID: String?
    @State private var hoveredItemID: String?
    @State private var hasActivated: Bool = false
    @FocusState private var searchFocused: Bool

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool {
        !trimmedQuery.isEmpty
    }

    private var canLaunchGames: Bool {
        !vm.isRunning && vm.runtimePaths != nil
    }

    /// Games in recent-first order for empty-query browsing.
    private var defaultGameItems: [PaletteItem] {
        LibrarySort.recent.sorted(vm.library).map { .game($0) }
    }

    private var defaultActionItems: [PaletteItem] {
        PaletteQuickAction.all.map { .action($0) }
    }

    /// Unified ranked items shown in the list and traversed by keyboard navigation.
    private var displayedItems: [PaletteItem] {
        guard isSearching else {
            return defaultGameItems + defaultActionItems
        }

        let q = trimmedQuery
        var scored: [ScoredPaletteItem] = []
        var order = 0

        for entry in LibrarySort.recent.sorted(vm.library) {
            var keywords: [String] = []
            if let store = entry.storeSource, !store.isEmpty { keywords.append(store) }
            keywords.append(contentsOf: entry.detectedAPIs)
            keywords.append(contentsOf: LauncherStyle.apiBadges(for: entry).map(\.text))
            keywords.append(entry.architecture)
            let exeName = URL(fileURLWithPath: entry.exePath).lastPathComponent
            if !exeName.isEmpty { keywords.append(exeName) }

            if let s = CommandPaletteMatcher.score(query: q, title: entry.title, keywords: keywords) {
                scored.append(ScoredPaletteItem(item: .game(entry), score: s, order: order))
            }
            order += 1
        }

        for action in PaletteQuickAction.all {
            if let s = CommandPaletteMatcher.score(query: q, title: action.title, keywords: action.keywords) {
                scored.append(ScoredPaletteItem(item: .action(action), score: s, order: order))
            }
            order += 1
        }

        return scored
            .sorted { a, b in
                if a.score != b.score { return a.score > b.score }
                return a.order < b.order
            }
            .map(\.item)
    }

    private var effectiveSelectedID: String? {
        let items = displayedItems
        if let selectedItemID, items.contains(where: { $0.id == selectedItemID }) {
            return selectedItemID
        }
        return items.first?.id
    }

    private var selectedItem: PaletteItem? {
        guard let id = effectiveSelectedID else { return nil }
        return displayedItems.first(where: { $0.id == id })
    }

    var body: some View {
        let items = displayedItems
        let activeID = effectiveSelectedID

        VStack(spacing: 0) {
            searchHeader
            DMHairline()
            resultsBody(items: items, activeID: activeID)
            footerBar(resultCount: items.count)
        }
        .frame(width: 580, height: 420)
        .background(.regularMaterial)
        .onAppear {
            selectedItemID = items.first?.id
            searchFocused = true
            DispatchQueue.main.async {
                searchFocused = true
            }
        }
        .onChange(of: query) {
            selectedItemID = displayedItems.first?.id
        }
        .onKeyPress(.upArrow) {
            moveSelection(by: -1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            moveSelection(by: 1)
            return .handled
        }
        .onKeyPress(keys: [.return]) { press in
            activateSelected(launchIfGame: press.modifiers.contains(.command))
            return .handled
        }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
    }

    // MARK: - Search header

    private var searchHeader: some View {
        HStack(spacing: DMSpacing.sm + 2) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(DMColor.inkMuted)

            TextField("Jump to game, launch, or run action…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 16, weight: .regular))
                .focused($searchFocused)
                .onSubmit {
                    activateSelected(launchIfGame: false)
                }
                .onKeyPress(.upArrow) {
                    moveSelection(by: -1)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    moveSelection(by: 1)
                    return .handled
                }
                .onKeyPress(keys: [.return]) { press in
                    activateSelected(launchIfGame: press.modifiers.contains(.command))
                    return .handled
                }
                .onKeyPress(.escape) {
                    dismiss()
                    return .handled
                }

            if !query.isEmpty {
                Button {
                    query = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(DMColor.inkFaint)
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            } else {
                keycapBadge("⌘K")
            }
        }
        .padding(.horizontal, DMSpacing.md)
        .padding(.vertical, DMSpacing.sm + 2)
        .background(DMColor.surface, in: RoundedRectangle(cornerRadius: DMRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DMRadius.md, style: .continuous)
                .strokeBorder(searchFocused ? DMColor.accent.opacity(0.55) : DMColor.hairline, lineWidth: 1)
        )
        .padding(.horizontal, DMSpacing.md)
        .padding(.vertical, DMSpacing.md)
    }

    // MARK: - Results list

    @ViewBuilder
    private func resultsBody(items: [PaletteItem], activeID: String?) -> some View {
        if items.isEmpty {
            VStack(spacing: DMSpacing.sm) {
                Spacer()
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(DMColor.inkFaint)
                Text("No matches for “\(trimmedQuery)”")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DMColor.inkMuted)
                Text("Try a game title, API badge (DX12, DX11, MetalFX), or launcher action.")
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkFaint)
                Button("Clear Search") {
                    query = ""
                    searchFocused = true
                }
                .buttonStyle(DMSecondaryButtonStyle())
                .padding(.top, DMSpacing.xs)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, DMSpacing.xl)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if isSearching {
                            sectionHeader("Results (\(items.count))")
                            ForEach(items) { item in
                                rowView(for: item, isSelected: item.id == activeID)
                                    .id(item.id)
                            }
                        } else {
                            let games = defaultGameItems
                            if !games.isEmpty {
                                sectionHeader("Library Games (\(games.count))")
                                ForEach(games) { item in
                                    rowView(for: item, isSelected: item.id == activeID)
                                        .id(item.id)
                                }
                            }
                            sectionHeader("Quick Actions")
                            ForEach(defaultActionItems) { item in
                                rowView(for: item, isSelected: item.id == activeID)
                                    .id(item.id)
                            }
                        }
                    }
                    .padding(.horizontal, DMSpacing.sm + 2)
                    .padding(.vertical, DMSpacing.sm)
                }
                .onChange(of: selectedItemID) { _, newID in
                    guard let newID else { return }
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(newID)
                    }
                }
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        DMSectionHeader(title)
            .padding(.horizontal, DMSpacing.sm)
            .padding(.top, DMSpacing.sm)
            .padding(.bottom, DMSpacing.xs)
    }

    @ViewBuilder
    private func rowView(for item: PaletteItem, isSelected: Bool) -> some View {
        switch item {
        case .game(let entry):
            gameRow(entry: entry, isSelected: isSelected, isHovered: hoveredItemID == item.id)
        case .action(let action):
            actionRow(action: action, isSelected: isSelected, isHovered: hoveredItemID == item.id)
        }
    }

    private func gameRow(entry: GameLibraryEntry, isSelected: Bool, isHovered: Bool) -> some View {
        let isRunningThis = vm.runningGameID == entry.id
        let playable = canLaunchGames

        return HStack(spacing: DMSpacing.sm + 2) {
            GameArtworkView(entry: entry, style: .icon, size: 30)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(entry.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DMColor.ink)
                        .lineLimit(1)
                    StorePill(source: entry.storeSource, gameID: entry.storeGameID)
                    ForEach(LauncherStyle.apiBadges(for: entry).prefix(3)) { badge in
                        BadgeView(badge: badge)
                    }
                }

                HStack(spacing: 5) {
                    if isRunningThis {
                        Text("Running · Inspect")
                            .foregroundStyle(DMColor.warning)
                    } else if playable {
                        Text("Inspect · ⌘↩ Play")
                            .foregroundStyle(DMColor.inkMuted)
                    } else {
                        Text(vm.runtimePaths == nil ? "Inspect · Runtime missing" : "Inspect")
                            .foregroundStyle(DMColor.inkMuted)
                    }

                    if entry.lastPlayedUtc != nil {
                        Text("· \(LauncherStyle.lastPlayedText(entry.lastPlayedUtc))")
                            .foregroundStyle(DMColor.inkFaint)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }
                .font(DMFont.rowCaption)
            }

            Spacer(minLength: DMSpacing.sm)

            if isRunningThis {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, DMSpacing.xs)
            } else {
                Button {
                    launchGame(entry)
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .foregroundStyle(DMColor.accent)
                        .background(DMColor.accentSurface, in: Capsule(style: .continuous))
                        .overlay(Capsule(style: .continuous).strokeBorder(DMColor.accent.opacity(0.28), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(!playable)
                .opacity(playable ? 1.0 : 0.4)
                .help(playable ? "Launch \(entry.title) (⌘↩)" : (vm.runtimePaths == nil ? "Runtime not installed" : "Another game is already running"))
            }
        }
        .padding(.horizontal, DMSpacing.sm + 2)
        .padding(.vertical, DMSpacing.sm - 1)
        .background(rowBackground(isSelected: isSelected, isHovered: isHovered))
        .contentShape(RoundedRectangle(cornerRadius: DMRadius.sm + 2, style: .continuous))
        .onTapGesture {
            selectGame(entry)
        }
        .onHover { hovering in
            hoveredItemID = hovering ? "game.\(entry.id)" : (hoveredItemID == "game.\(entry.id)" ? nil : hoveredItemID)
        }
    }

    private func actionRow(action: PaletteQuickAction, isSelected: Bool, isHovered: Bool) -> some View {
        let isCurrentView: Bool = {
            switch action.kind {
            case .posterGallery: return vm.showGalleryView
            case .detailInspector: return !vm.showGalleryView
            default: return false
            }
        }()
        let isBusy = action.kind == .scanLibrary && vm.isScanning
        let tileShape = RoundedRectangle(cornerRadius: DMRadius.sm + 1, style: .continuous)

        return HStack(spacing: DMSpacing.sm + 2) {
            Image(systemName: action.systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isSelected ? DMColor.accent : action.tint)
                .frame(width: 30, height: 30)
                .background(isSelected ? DMColor.accentSurface : DMColor.surfaceRaised, in: tileShape)
                .overlay(tileShape.strokeBorder(isSelected ? DMColor.accent.opacity(0.28) : DMColor.hairline, lineWidth: 1))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(action.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DMColor.ink)
                        .lineLimit(1)
                    if isCurrentView {
                        DMPill(text: "Active", tone: .accent)
                    }
                }
                Text(action.subtitle)
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: DMSpacing.sm)

            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, DMSpacing.xs)
            } else if let shortcut = action.shortcutHint {
                keycapBadge(shortcut)
            }
        }
        .padding(.horizontal, DMSpacing.sm + 2)
        .padding(.vertical, DMSpacing.sm - 1)
        .background(rowBackground(isSelected: isSelected, isHovered: isHovered))
        .contentShape(RoundedRectangle(cornerRadius: DMRadius.sm + 2, style: .continuous))
        .onTapGesture {
            performAction(action)
        }
        .onHover { hovering in
            hoveredItemID = hovering ? action.id : (hoveredItemID == action.id ? nil : hoveredItemID)
        }
    }

    @ViewBuilder
    private func rowBackground(isSelected: Bool, isHovered: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: DMRadius.sm + 2, style: .continuous)
        if isSelected {
            shape
                .fill(DMColor.accentSurface)
                .overlay(shape.strokeBorder(DMColor.accent.opacity(0.32), lineWidth: 1))
        } else if isHovered {
            shape.fill(DMColor.surfaceRaised)
        } else {
            Color.clear
        }
    }

    private func keycapBadge(_ label: String) -> some View {
        DMPill(text: label, monospaced: true)
    }

    // MARK: - Footer bar

    private func footerBar(resultCount: Int) -> some View {
        DMSheetFooter {
            Text("↑↓ Navigate · ↩ Open · Esc Close")
        } trailing: {
            if selectedItem?.isGame == true && canLaunchGames {
                Text("⌘↩ Play")
                    .font(DMFont.rowCaption.weight(.medium))
                    .foregroundStyle(DMColor.accent)
                Text("·")
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkFaint)
            }
            Text("\(resultCount) item\(resultCount == 1 ? "" : "s")")
                .font(DMFont.rowCaption)
                .foregroundStyle(DMColor.inkFaint)
                .monospacedDigit()
        }
    }

    // MARK: - Navigation & execution

    private func moveSelection(by delta: Int) {
        let items = displayedItems
        guard !items.isEmpty else {
            selectedItemID = nil
            return
        }
        let currentIndex = effectiveSelectedID.flatMap { id in
            items.firstIndex(where: { $0.id == id })
        } ?? 0
        let nextIndex = (currentIndex + delta + items.count) % items.count
        selectedItemID = items[nextIndex].id
    }

    private func activateSelected(launchIfGame: Bool) {
        guard let item = selectedItem else { return }
        switch item {
        case .game(let entry):
            if launchIfGame && canLaunchGames {
                launchGame(entry)
            } else {
                selectGame(entry)
            }
        case .action(let action):
            performAction(action)
        }
    }

    private func selectGame(_ entry: GameLibraryEntry) {
        guard !hasActivated else { return }
        hasActivated = true
        vm.selectedID = entry.id
        vm.showGalleryView = false
        vm.showStorefrontsView = false
        dismiss()
    }

    private func launchGame(_ entry: GameLibraryEntry) {
        guard !hasActivated else { return }
        hasActivated = true
        vm.selectedID = entry.id
        vm.showGalleryView = false
        vm.showStorefrontsView = false
        dismiss()
        if canLaunchGames {
            vm.play(entry)
        }
    }

    private func performAction(_ action: PaletteQuickAction) {
        guard !hasActivated else { return }
        hasActivated = true
        dismiss()

        let run: @MainActor () -> Void = {
            switch action.kind {
            case .scanLibrary:
                vm.scanLibrary()
            case .addExeOrFolder:
                vm.openAddPanel()
            case .systemHealth:
                vm.openSystemHealth()
            case .prefixManager:
                vm.openPrefixManager()
            case .launchHistory:
                vm.openLaunchHistory()
            case .profileBrowser:
                vm.openProfileBrowser()
            case .hudCustomizer:
                vm.openHUDCustomizer()
            case .logTriage:
                vm.openLogTriage()
            case .controllers:
                vm.openControllers()
            case .checkUpdates:
                vm.openUpdates()
            case .posterGallery:
                vm.showStorefrontsView = false
                vm.showGalleryView = true
            case .detailInspector:
                vm.showStorefrontsView = false
                vm.showGalleryView = false
            case .exportBackup:
                vm.exportLibraryBackup()
            case .importBackup:
                vm.importLibraryBackup()
            case .exportSupportBundle:
                vm.exportDiagnosticsBundle()
            case .libraryReport:
                vm.openLibraryReport()
            case .collectionsManager:
                vm.openCollectionsManager()
            case .saveBackups:
                vm.openSaveBackups()
            }
        }

        if action.presentsModal {
            // Defer modal sheets and NSOpenPanel/NSSavePanel slightly so this sheet finishes
            // dismissing and `vm.isPresentingModal` clears before the target sheet presents.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                run()
            }
        } else {
            run()
        }
    }
}

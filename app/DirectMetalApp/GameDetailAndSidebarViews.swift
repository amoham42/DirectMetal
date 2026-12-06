import AppKit
import SwiftUI

// Sidebar, per-game detail inspector shell, and the welcome / empty state.
// Hero: GameDetailHeroView.swift · Tabs: GameSettingsPanel.swift, GameDiagnosticsPanel.swift ·
// Tokens & primitives: DirectMetalTheme.swift · Components: LauncherComponents.swift

// MARK: - Sidebar

struct LibrarySidebar: View {
    @ObservedObject var vm: DirectMetalViewModel
    @FocusState private var searchFocused: Bool

    private var headerText: String {
        let shown = vm.filteredLibrary.count
        return vm.isFiltering ? "Showing \(shown) of \(vm.library.count)" : "Library · \(vm.library.count)"
    }

    var body: some View {
        List(selection: $vm.selectedID) {
            Section {
                ForEach(vm.filteredLibrary) { entry in
                    GameRow(entry: entry, isRunning: vm.runningGameID == entry.id)
                        .tag(entry.id as String?)
                        .contextMenu { rowMenu(entry) }
                }
            } header: {
                HStack(spacing: DMSpacing.sm) {
                    Text(headerText.uppercased())
                        .font(DMFont.eyebrow)
                        .tracking(0.7)
                        .monospacedDigit()
                    Spacer(minLength: 0)
                    sortMenu
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $vm.searchText, placement: .sidebar, prompt: "Search games")
        .searchFocused($searchFocused)
        .onChange(of: vm.searchFocusRequest) {
            searchFocused = true
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if !vm.library.isEmpty {
                VStack(spacing: 0) {
                    filterStrip
                    if !vm.collections.isEmpty {
                        collectionsStrip
                    }
                    DMHairline()
                }
            }
        }
        .overlay { emptyOverlay }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
    }

    // MARK: Row menu

    @ViewBuilder
    private func rowMenu(_ entry: GameLibraryEntry) -> some View {
        Button("Play") { vm.play(entry) }
            .disabled(vm.isRunning || vm.runtimePaths == nil)
        Button(entry.isFavorite ? "Remove from Favorites" : "Pin to Favorites") {
            vm.toggleFavorite(entry)
        }
        Menu("Collections") {
            if vm.collections.isEmpty {
                Text("No collections yet")
            } else {
                ForEach(vm.collections) { col in
                    let isMember = col.gameIDs.contains(entry.id)
                    Button {
                        vm.toggleGame(entry, inCollection: col.id)
                    } label: {
                        Label(col.name, systemImage: isMember ? "checkmark.circle.fill" : col.symbolName)
                    }
                }
            }
            Divider()
            Button("Manage Collections…") { vm.openCollectionsManager() }
        }
        Divider()
        Button("Inspect Launch Plan…") {
            vm.selectedID = entry.id
            vm.openLaunchPlan()
        }
        Button("Create Spotlight / Dock Shortcut") { vm.createGameShortcut(entry) }
        Button("Show in Finder") { vm.revealInFinder(entry) }
        Button("Re-inspect Executable") { vm.reinspect(entry) }
        Divider()
        Button("Remove from Library…", role: .destructive) {
            vm.selectedID = entry.id
            vm.showRemoveConfirm = true
        }
    }

    // MARK: Header controls

    private var sortMenu: some View {
        Menu {
            Picker("Sort By", selection: $vm.librarySort) {
                ForEach(LibrarySort.allCases) { sort in
                    Label(sort.rawValue, systemImage: sort.systemImage).tag(sort)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 3) {
                Text(vm.librarySort.rawValue)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .font(.system(size: 10.5, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Sort library: \(vm.librarySort.rawValue)")
    }

    /// Quick filter chips with live counts.
    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DMSpacing.xs + 1) {
                ForEach(LibraryFilter.allCases) { filter in
                    FilterChip(title: filter.rawValue, count: vm.filterCount(filter), tint: filter.tint,
                               isSelected: vm.libraryFilter == filter) {
                        vm.libraryFilter = (vm.libraryFilter == filter && filter != .all) ? .all : filter
                    }
                    .help(filter.help)
                }
            }
            .padding(.horizontal, DMSpacing.md)
            .padding(.vertical, DMSpacing.sm - 2)
        }
    }

    /// Collection filter pills (shown once the user has created a collection).
    private var collectionsStrip: some View {
        HStack(spacing: DMSpacing.xs) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DMSpacing.xs + 1) {
                    ForEach(vm.collections) { col in
                        let isSelected = vm.activeCollectionID == col.id
                        FilterChip(title: col.name, count: vm.collectionCount(col), tint: DMColor.accent,
                                   isSelected: isSelected) {
                            vm.activeCollectionID = isSelected ? nil : col.id
                        }
                        .help(isSelected ? "Clear collection filter “\(col.name)”" : "Filter library to collection “\(col.name)”")
                    }
                }
                .padding(.leading, DMSpacing.md)
                .padding(.vertical, 2)
            }
            Button {
                vm.openCollectionsManager()
            } label: {
                Image(systemName: "folder.badge.plus").font(.system(size: 11))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(DMColor.inkMuted)
            .padding(.trailing, DMSpacing.md)
            .help("Manage Game Collections (⇧⌘C)")
        }
        .padding(.bottom, DMSpacing.sm - 2)
    }

    // MARK: Empty & footer

    @ViewBuilder
    private var emptyOverlay: some View {
        if vm.library.isEmpty {
            VStack(spacing: DMSpacing.sm) {
                if vm.isScanning {
                    ProgressView().controlSize(.small)
                    Text("Scanning…").font(.callout).foregroundStyle(DMColor.inkMuted)
                } else {
                    Image(systemName: "tray").font(.title2).foregroundStyle(DMColor.inkFaint)
                    Text("No games yet").font(.callout).foregroundStyle(DMColor.inkMuted)
                }
            }
        } else if vm.filteredLibrary.isEmpty {
            VStack(spacing: DMSpacing.sm) {
                Text(vm.filteredEmptyMessage)
                    .font(.callout)
                    .foregroundStyle(DMColor.inkMuted)
                    .multilineTextAlignment(.center)
                Button("Clear Filters") { vm.clearFilters() }
                    .buttonStyle(.borderless)
                    .foregroundStyle(DMColor.accent)
                    .font(.callout)
            }
            .padding(.horizontal, DMSpacing.lg)
        }
    }

    /// Single-row footer: compact labels that never wrap at the 250 pt minimum sidebar width.
    private var footer: some View {
        VStack(spacing: 0) {
            DMHairline()
            HStack(spacing: DMSpacing.md) {
                Button {
                    vm.scanLibrary()
                } label: {
                    if vm.isScanning {
                        HStack(spacing: 5) { ProgressView().controlSize(.mini); Text("Scanning") }
                    } else {
                        Label("Scan", systemImage: "arrow.clockwise")
                    }
                }
                .fixedSize()
                .disabled(vm.isScanning)
                .help("Scan prefixes, Steam, GOG and Epic libraries and game folders (⌘R)")

                Button {
                    vm.openAddPanel()
                } label: {
                    Label("Add Game…", systemImage: "plus")
                }
                .fixedSize()
                .help("Add a Windows .exe or scan a game folder (⌘O)")

                Spacer(minLength: 0)

                Button {
                    vm.showRemoveConfirm = true
                } label: {
                    Image(systemName: "minus")
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .disabled(vm.selectedEntry == nil)
                .help("Remove the selected game from the library")
                .accessibilityLabel("Remove Selected Game")
            }
            .labelStyle(.titleAndIcon)
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .buttonStyle(.borderless)
            .foregroundStyle(DMColor.inkMuted)
            .padding(.horizontal, DMSpacing.md)
            .padding(.vertical, DMSpacing.sm)
        }
        .background(.bar)
    }
}

// MARK: - Detail

enum GameDetailTab: String, CaseIterable, Identifiable {
    case play = "Play & Graphics"
    case environment = "Environment & Mods"
    case diagnostics = "Diagnostics & Storage"

    static let defaultsKey = "DirectMetal.detailTab"
    var id: String { rawValue }
}

struct GameDetailView: View {
    @ObservedObject var vm: DirectMetalViewModel
    @ObservedObject var peripherals: PeripheralMonitor
    let entry: GameLibraryEntry

    @AppStorage(GameDetailTab.defaultsKey) private var tabRaw = GameDetailTab.play.rawValue
    @State private var driftItem: ExecutableDriftItem?
    @State private var verifying = false

    private var live: GameLibraryEntry { vm.library.first(where: { $0.id == entry.id }) ?? entry }

    private var tab: Binding<GameDetailTab> {
        Binding(get: { GameDetailTab(rawValue: tabRaw) ?? .play }, set: { tabRaw = $0.rawValue })
    }

    var body: some View {
        let e = live
        ScrollView {
            VStack(alignment: .leading, spacing: DMSpacing.xl - 4) {
                if vm.runtimePaths == nil {
                    RuntimeSetupCard(vm: vm)
                }
                GameDetailHero(vm: vm, entry: e) {
                    tab.wrappedValue = .environment
                    verifyExecutable(e)
                }
                PeripheralStrip(monitor: peripherals, onControllers: { vm.showControllerSheet = true },
                                gpuSummary: vm.gpuSummary)
                HStack(spacing: DMSpacing.md) {
                    Picker("Inspector", selection: tab) {
                        ForEach(GameDetailTab.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Spacer(minLength: DMSpacing.sm)
                    Label("Saved automatically", systemImage: "checkmark.circle")
                        .labelStyle(DMQuietLabelStyle())
                        .font(DMFont.rowCaption)
                        .foregroundStyle(DMColor.inkFaint)
                        .lineLimit(1)
                        .help("Per-game changes save to library.json as you make them")
                }
                .padding(.top, DMSpacing.xs)
                Group {
                    switch tab.wrappedValue {
                    case .play:
                        GamePlaySettingsTab(vm: vm, peripherals: peripherals, entry: e)
                    case .environment:
                        GameEnvironmentTab(vm: vm, entry: e, driftItem: driftItem, isVerifying: verifying) {
                            verifyExecutable(e)
                        }
                    case .diagnostics:
                        GameDiagnosticsTab(vm: vm, entry: e)
                    }
                }
            }
            .padding(DMSpacing.xl)
            .frame(maxWidth: DMLayout.contentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .navigationTitle(e.title)
        .navigationSubtitle(vm.gpuSummary)
    }

    /// Read-only PE drift audit for this game, run off the main thread.
    private func verifyExecutable(_ e: GameLibraryEntry) {
        guard !verifying else { return }
        verifying = true
        Task { @MainActor in
            let report = await withCheckedContinuation { (cont: CheckedContinuation<ExecutableDriftReport, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    cont.resume(returning: ExecutableDriftDetector.audit(library: [e]))
                }
            }
            driftItem = report.items.first
            verifying = false
            if let item = report.items.first {
                vm.statusMessage = "Verified \(e.title): \(item.status.rawValue). \(item.recommendation)"
            }
        }
    }
}

// MARK: - Welcome / empty state

struct WelcomeView: View {
    @ObservedObject var vm: DirectMetalViewModel
    @ObservedObject var peripherals: PeripheralMonitor

    var body: some View {
        let d = peripherals.display
        ScrollView {
            VStack(alignment: .leading, spacing: DMSpacing.xl) {
                if vm.runtimePaths == nil {
                    RuntimeSetupCard(vm: vm)
                }
                VStack(alignment: .leading, spacing: DMSpacing.md) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 64, height: 64)
                        .accessibilityHidden(true)
                    Text(vm.library.isEmpty ? "DIRECTX ON APPLE SILICON" : "\(vm.library.count) GAMES IN YOUR LIBRARY")
                        .font(DMFont.eyebrow)
                        .tracking(0.9)
                        .foregroundStyle(DMColor.inkMuted)
                        .padding(.top, DMSpacing.xs)
                    Text(vm.library.isEmpty ? "Welcome to DirectMetal" : "Select a game")
                        .font(.system(size: 30, weight: .bold))
                    Text(vm.library.isEmpty
                         ? "Run Windows DirectX 9, 10, 11 and 12 games natively on your Mac. Scan your Steam, GOG and Epic libraries, or add a game's .exe."
                         : "Pick a game in the sidebar to tune its graphics, check its launch plan and play.")
                        .font(.system(size: 14))
                        .foregroundStyle(DMColor.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 480, alignment: .leading)
                }
                HStack(spacing: DMSpacing.sm) {
                    Button {
                        vm.scanLibrary()
                    } label: {
                        Label(vm.isScanning ? "Scanning…" : "Scan Library", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(DMPrimaryButtonStyle(large: true))
                    .disabled(vm.isScanning)
                    Button {
                        vm.openAddPanel()
                    } label: {
                        Label("Add Windows .exe…", systemImage: "plus")
                    }
                    .buttonStyle(DMSecondaryButtonStyle(large: true))
                    Button("Browse \(GameProfileRegistry.shared.profiles.count) Profiles") {
                        vm.openProfileBrowser()
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DMColor.accent)
                    .padding(.leading, DMSpacing.xs)
                }
                DMSection("This Mac", systemImage: "laptopcomputer") {
                    DMCard(padding: 0) {
                        VStack(spacing: 0) {
                            DMKeyValueRow("Graphics", vm.gpuSummary)
                            DMKeyValueRow("Display", d.resolutionLabel)
                            DMKeyValueRow("Refresh", d.refreshLabel)
                            DMKeyValueRow("HDR", d.hdrLabel)
                            DMKeyValueRow("Controller", peripherals.controllers.first?.summary ?? "None connected",
                                          showsDivider: false)
                        }
                        .padding(.horizontal, DMSpacing.lg)
                        .padding(.vertical, DMSpacing.xs)
                    }
                }
                .frame(maxWidth: 520)
                Label("Drop a Windows .exe or a game folder anywhere on this window to add it.", systemImage: "arrow.down.doc")
                    .labelStyle(DMQuietLabelStyle())
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkFaint)
            }
            .padding(DMSpacing.xxl + 8)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onAppear { peripherals.refresh() }
        .navigationTitle("DirectMetal")
    }
}

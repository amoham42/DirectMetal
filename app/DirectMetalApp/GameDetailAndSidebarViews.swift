import AppKit
import SwiftUI

// Consumer sidebar navigation (Library · Stores · Collections · Recent) and the calm Game Page shell.
// Hero: GameDetailHeroView.swift · Quick controls & power-user tabs: GameSettingsPanel.swift,
// GameDiagnosticsPanel.swift · Stores: StorefrontHubView.swift · Tokens: DirectMetalTheme.swift

// MARK: - Sidebar

/// One sidebar destination. Selection is derived from view-model state, so toolbar, menus and the
/// command palette always keep the highlight in sync.
enum SidebarDestination: Hashable {
    case allGames
    case favorites
    case stores
    case store(StorefrontKind)
    case collection(String)
    case game(String)
}

struct LibrarySidebar: View {
    @ObservedObject var vm: DirectMetalViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var visibleStores: [StorefrontKind] {
        StorefrontKind.allCases.filter { $0.isPrimary || vm.isStorefrontConnected($0) }
    }

    private var recentGames: [GameLibraryEntry] {
        Array(LibrarySort.recent.sorted(vm.library).prefix(6))
    }

    private var favoritesCount: Int {
        vm.library.reduce(0) { $0 + ($1.isFavorite ? 1 : 0) }
    }

    private var selection: Binding<SidebarDestination?> {
        Binding(get: { currentDestination }, set: { if let dest = $0 { navigate(to: dest) } })
    }

    private var currentDestination: SidebarDestination? {
        if vm.showStorefrontsView { return .stores }
        if !vm.showGalleryView, let id = vm.selectedID { return .game(id) }
        if let store = vm.activeStoreFilter { return .store(store) }
        if let col = vm.activeCollectionID { return .collection(col) }
        switch vm.libraryFilter {
        case .all: return .allGames
        case .favorites: return .favorites
        default: return nil
        }
    }

    var body: some View {
        List(selection: selection) {
            Section("Library") {
                navRow("All Games", systemImage: "square.grid.2x2") {
                    countLabel(vm.library.count)
                }
                .tag(SidebarDestination.allGames)
                navRow("Favorites", systemImage: "star") {
                    countLabel(favoritesCount)
                }
                .tag(SidebarDestination.favorites)
                navRow("Connect Stores", systemImage: "link") {
                    if vm.connectedStoreCount > 0 {
                        countLabel(vm.connectedStoreCount)
                    } else {
                        Text("Set up").font(DMFont.rowCaption).foregroundStyle(DMColor.accent)
                    }
                }
                .tag(SidebarDestination.stores)
            }

            Section("Stores") {
                ForEach(visibleStores) { kind in
                    storeRow(kind).tag(SidebarDestination.store(kind))
                }
            }

            Section {
                if vm.collections.isEmpty {
                    Button {
                        vm.openCollectionsManager()
                    } label: {
                        Label("New Collection…", systemImage: "plus")
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(DMColor.accent)
                    .help("Group games into collections (⇧⌘C)")
                    .selectionDisabled()
                } else {
                    ForEach(vm.collections) { col in
                        navRow(col.name, systemImage: col.symbolName) {
                            countLabel(col.gameIDs.filter { id in vm.library.contains(where: { $0.id == id }) }.count)
                        }
                        .tag(SidebarDestination.collection(col.id))
                    }
                }
            } header: {
                HStack {
                    Text("Collections")
                    Spacer(minLength: 0)
                    Button {
                        vm.openCollectionsManager()
                    } label: {
                        Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(DMColor.inkMuted)
                    .help("Manage Collections (⇧⌘C)")
                    .accessibilityLabel("Manage Collections")
                }
            }

            if !vm.library.isEmpty {
                Section("Recent") {
                    ForEach(recentGames) { entry in
                        recentRow(entry)
                            .tag(SidebarDestination.game(entry.id))
                            .contextMenu { rowMenu(entry) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
    }

    // MARK: Navigation

    private func navigate(to dest: SidebarDestination) {
        switch dest {
        case .allGames: vm.selectLibraryHome()
        case .favorites: vm.selectFavoritesView()
        case .stores: vm.openStorefrontsHub()
        case .store(let kind): vm.selectStorefrontFilter(kind)
        case .collection(let id):
            vm.showStorefrontsView = false
            vm.showGalleryView = true
            vm.activeStoreFilter = nil
            vm.libraryFilter = .all
            vm.activeCollectionID = id
        case .game(let id):
            vm.showStorefrontsView = false
            vm.showGalleryView = false
            vm.selectedID = id
        }
    }

    // MARK: Rows

    private func navRow<Trailing: View>(_ title: String, systemImage: String,
                                        @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: DMSpacing.sm) {
            Label(title, systemImage: systemImage)
                .lineLimit(1)
            Spacer(minLength: DMSpacing.xs)
            trailing()
        }
    }

    private func countLabel(_ count: Int) -> some View {
        Text("\(count)")
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(DMColor.inkFaint)
            .contentTransition(.numericText(value: Double(count)))
            .animation(reduceMotion ? nil : DMMotion.snappy, value: count)
    }

    private func storeRow(_ kind: StorefrontKind) -> some View {
        let connected = vm.isStorefrontConnected(kind)
        return HStack(spacing: DMSpacing.sm) {
            Label(kind.displayName, systemImage: kind.symbolName)
                .lineLimit(1)
            Spacer(minLength: DMSpacing.xs)
            if vm.activeStorefrontTask == kind {
                DMLiveDot(size: 6)
                    .help("\(kind.displayName) is open — new games appear automatically")
                    .accessibilityLabel("Open")
            } else if connected {
                HStack(spacing: 5) {
                    DMStatusDot(tone: .success)
                    countLabel(vm.storeGameCount(kind))
                }
                .accessibilityLabel("Connected, \(vm.storeGameCount(kind)) games")
            } else {
                Text("Connect")
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkFaint)
            }
        }
        .help(connected ? "Show your \(kind.displayName) games" : "Connect \(kind.displayName)")
    }

    private func recentRow(_ entry: GameLibraryEntry) -> some View {
        HStack(spacing: DMSpacing.sm) {
            GameArtworkView(entry: entry, style: .icon, size: 18)
            Text(entry.title)
                .lineLimit(1)
            Spacer(minLength: 0)
            if vm.runningGameID == entry.id {
                DMLiveDot(size: 6)
                    .help("Running")
                    .accessibilityLabel("Running")
            }
        }
    }

    @ViewBuilder
    private func rowMenu(_ entry: GameLibraryEntry) -> some View {
        Button("Play") { vm.play(entry) }
            .disabled(vm.isRunning || vm.runtimePaths == nil)
        Button(entry.isFavorite ? "Remove from Favorites" : "Add to Favorites") {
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
        Button("Create Dock Shortcut") { vm.createGameShortcut(entry) }
        Button("Show in Finder") { vm.revealInFinder(entry) }
        Divider()
        Button("Remove from Library…", role: .destructive) {
            vm.selectedID = entry.id
            vm.showRemoveConfirm = true
        }
    }

    // MARK: Footer

    /// Single-row footer that never wraps at the 250 pt minimum sidebar width.
    private var footer: some View {
        VStack(spacing: 0) {
            DMHairline()
            HStack(spacing: DMSpacing.sm) {
                Button {
                    vm.openStorefrontsHub()
                } label: {
                    Label("Connect Store", systemImage: "plus")
                }
                .help("Connect Steam, Epic Games, GOG and more")
                Spacer(minLength: 0)
                Button {
                    vm.scanLibrary()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .symbolEffect(.rotate, options: .repeating, isActive: vm.isScanning && !reduceMotion)
                }
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
                .disabled(vm.isScanning)
                .help("Sync games from your connected stores (⌘R)")
                .accessibilityLabel("Sync Library")
            }
            .labelStyle(.titleAndIcon)
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .fixedSize(horizontal: false, vertical: true)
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
    @State private var showAdvanced = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var live: GameLibraryEntry { vm.library.first(where: { $0.id == entry.id }) ?? entry }

    private var tab: Binding<GameDetailTab> {
        Binding(get: { GameDetailTab(rawValue: tabRaw) ?? .play }, set: { tabRaw = $0.rawValue })
    }

    var body: some View {
        let e = live
        ScrollView {
            VStack(alignment: .leading, spacing: DMSpacing.xl - 4) {
                breadcrumb
                if vm.runtimePaths == nil {
                    RuntimeSetupCard(vm: vm)
                }
                GameDetailHero(vm: vm, entry: e)
                if let failed = vm.failedLaunch(for: e.id) {
                    LaunchRecoveryCard(vm: vm, entry: e, diagnostics: failed)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                }
                GameQuickControlsCard(vm: vm, peripherals: peripherals, entry: e)
                advancedDisclosure(e)
            }
            .animation(reduceMotion ? nil : DMMotion.smooth, value: vm.failedLaunch(for: e.id)?.startedAt)
            .padding(DMSpacing.xl)
            .frame(maxWidth: DMLayout.contentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .navigationTitle(e.title)
        .background { escapeToLibrary }
    }

    /// Esc returns to the Library shelf; while a text field is being edited it only ends editing.
    private var escapeToLibrary: some View {
        Button("Back to Library") {
            if let window = NSApp.keyWindow, window.firstResponder is NSText {
                window.makeFirstResponder(nil)
                return
            }
            vm.showStorefrontsView = false
            vm.showGalleryView = true
        }
        .keyboardShortcut(.cancelAction)
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    private var breadcrumb: some View {
        Button {
            vm.showStorefrontsView = false
            vm.showGalleryView = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                Text("Library")
            }
            .font(.system(size: 13, weight: .medium))
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(DMColor.accent)
        .help("Back to your library (Esc or ⌘[)")
        .keyboardShortcut("[", modifiers: .command)
    }

    // MARK: Advanced & Troubleshooting

    private func advancedDisclosure(_ e: GameLibraryEntry) -> some View {
        VStack(alignment: .leading, spacing: DMSpacing.lg) {
            Button {
                if reduceMotion {
                    showAdvanced.toggle()
                } else {
                    withAnimation(DMMotion.smooth) { showAdvanced.toggle() }
                }
            } label: {
                DMCard(padding: DMSpacing.md + 2) {
                    HStack(spacing: DMSpacing.md) {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(DMColor.inkMuted)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Advanced & Troubleshooting")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(DMColor.ink)
                            Text("Engine, graphics backend, Wine prefix, mods, launch plan & shader cache")
                                .font(DMFont.rowCaption)
                                .foregroundStyle(DMColor.inkMuted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: DMSpacing.sm)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DMColor.inkFaint)
                            .rotationEffect(.degrees(showAdvanced ? 90 : 0))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .dmHoverLift()
            .accessibilityLabel("Advanced and Troubleshooting")
            .accessibilityValue(showAdvanced ? "Expanded" : "Collapsed")

            if showAdvanced {
                advancedContent(e)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func advancedContent(_ e: GameLibraryEntry) -> some View {
        VStack(alignment: .leading, spacing: DMSpacing.lg) {
            HStack(spacing: DMSpacing.md) {
                Picker("Inspector", selection: tab) {
                    ForEach(GameDetailTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer(minLength: DMSpacing.sm)
                Button("Inspect Launch Plan…") {
                    vm.selectedID = e.id
                    vm.openLaunchPlan()
                }
                .buttonStyle(DMSecondaryButtonStyle())
                .help("Dry-run the resolved launch: engine, environment, prefix and DLL overrides (⇧⌘I)")
            }
            switch tab.wrappedValue {
            case .play:
                GamePlaySettingsTab(vm: vm, peripherals: peripherals, entry: e)
            case .environment:
                GameEnvironmentTab(vm: vm, entry: e, driftItem: driftItem, isVerifying: verifying) {
                    verifyExecutable(e)
                }
            case .diagnostics:
                VStack(alignment: .leading, spacing: DMSpacing.xl) {
                    PeripheralStrip(monitor: peripherals, onControllers: { vm.openControllers() },
                                    gpuSummary: vm.gpuSummary)
                    GameDiagnosticsTab(vm: vm, entry: e)
                }
            }
            Label("Changes save automatically", systemImage: "checkmark.circle")
                .labelStyle(DMQuietLabelStyle())
                .font(DMFont.rowCaption)
                .foregroundStyle(DMColor.inkFaint)
        }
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

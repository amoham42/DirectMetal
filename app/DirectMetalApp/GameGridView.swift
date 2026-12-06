import AppKit
import SwiftUI

// Default visual library shelf: section header with search & sort, a storefront quick-connect strip, and
// consumer poster cards (title + store + playtime only). Design system: DirectMetalTheme.swift ·
// artwork loader: LauncherComponents.swift · stores: StorefrontHubView.swift

// MARK: - Empty-state text (pure, unit-tested)

enum LibraryEmptyState {
    /// True when search, quick filter or a collection narrows the library.
    static func hasActiveFilters(query: String, filter: LibraryFilter, collectionID: String?) -> Bool {
        filter != .all || collectionID != nil || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Message shown when the filtered library is empty; names the search, filter and collection in play.
    static func message(query rawQuery: String, filter: LibraryFilter, collectionName: String?) -> String {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filterScope = filter == .all ? "" : " in \(filter.rawValue)"
        let collectionScope = collectionName.map { " in “\($0)”" } ?? ""
        if !query.isEmpty {
            return "No matches for “\(query)”\(filterScope)\(collectionScope)"
        }
        if let collectionName {
            return filter == .all
                ? "No games in collection “\(collectionName)”"
                : "No \(filter.rawValue) games in “\(collectionName)”"
        }
        return filter == .all ? "No games in your library" : "No \(filter.rawValue) games in your library"
    }
}

extension DirectMetalViewModel {
    var hasActiveLibraryFilters: Bool {
        LibraryEmptyState.hasActiveFilters(query: searchText, filter: libraryFilter, collectionID: activeCollectionID)
    }

    var filteredEmptyMessage: String {
        LibraryEmptyState.message(query: searchText, filter: libraryFilter, collectionName: activeCollection?.name)
    }
}

// MARK: - Library shelf (default screen)

struct GamePosterGridView: View {
    @ObservedObject var vm: DirectMetalViewModel
    let onSelect: (GameLibraryEntry) -> Void

    @AppStorage("DirectMetal.hideStoreQuickConnect") private var hideQuickConnect = false
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let gridColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 220, maximum: 290), spacing: DMSpacing.lg),
    ]

    init(vm: DirectMetalViewModel, onSelect: @escaping (GameLibraryEntry) -> Void = { _ in }) {
        self.vm = vm
        self.onSelect = onSelect
    }

    /// Section title: active collection, store, Favorites, a power-user filter, or All Games.
    private var sectionTitle: String {
        if let col = vm.activeCollection { return col.name }
        if let store = vm.activeStoreFilter { return store.displayName }
        switch vm.libraryFilter {
        case .all: return "All Games"
        case .favorites: return "Favorites"
        default: return "\(vm.libraryFilter.rawValue) Games"
        }
    }

    private var showQuickConnect: Bool {
        !hideQuickConnect && vm.activeStoreFilter == nil && vm.connectedPrimaryStoreCount < 2
    }

    /// Which top-level state the shelf shows. The skeleton covers the first-launch scan so the Stores hub never
    /// flashes before a library that is about to appear.
    private enum ShelfPhase: Hashable { case syncing, onboarding, shelf }

    private var phase: ShelfPhase {
        if vm.library.isEmpty && vm.isScanning { return .syncing }
        if vm.library.isEmpty && !vm.isFiltering { return .onboarding }
        return .shelf
    }

    var body: some View {
        ZStack {
            switch phase {
            case .syncing:
                LibrarySyncSkeletonView()
                    .transition(.opacity)
            case .onboarding:
                StorefrontHubView(vm: vm)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985)))
            case .shelf:
                shelf
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985)))
            }
        }
        .animation(reduceMotion ? nil : DMMotion.gentle, value: phase)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var shelf: some View {
        let entries = vm.filteredLibrary
        return ScrollView {
            VStack(alignment: .leading, spacing: DMSpacing.lg) {
                headerBar(count: entries.count)
                if showQuickConnect {
                    StorefrontQuickConnectStrip(vm: vm) { hideQuickConnect = true }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if entries.isEmpty {
                    filteredEmptyState
                        .transition(.opacity)
                } else {
                    LazyVGrid(columns: Self.gridColumns, spacing: DMSpacing.lg + 2) {
                        ForEach(entries) { entry in
                            GamePosterCard(vm: vm, entry: entry, onSelect: onSelect)
                                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
                        }
                    }
                }
            }
            .animation(reduceMotion ? nil : DMMotion.gentle, value: entries.map(\.id))
            .animation(reduceMotion ? nil : DMMotion.smooth, value: showQuickConnect)
            .padding(DMSpacing.xl)
        }
        .navigationTitle(sectionTitle)
        .onAppear { consumeSearchFocusRequest() }
        .onChange(of: vm.searchFocusRequest) { consumeSearchFocusRequest() }
    }

    private func consumeSearchFocusRequest() {
        guard vm.searchFocusPending else { return }
        vm.searchFocusPending = false
        searchFocused = true
    }

    // MARK: Header bar

    private func headerBar(count: Int) -> some View {
        HStack(alignment: .center, spacing: DMSpacing.md) {
            HStack(alignment: .firstTextBaseline, spacing: DMSpacing.sm) {
                Text(sectionTitle)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(DMColor.ink)
                    .lineLimit(1)
                Text("\(count)")
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(DMColor.inkFaint)
                    .contentTransition(.numericText(value: Double(count)))
                    .animation(reduceMotion ? nil : DMMotion.snappy, value: count)
            }
            Spacer(minLength: DMSpacing.sm)
            if let store = vm.activeStoreFilter, vm.storefrontStatuses[store]?.canOpenClient == true {
                Button("Open \(store.shortName)") { vm.openStorefront(store) }
                    .buttonStyle(DMSecondaryButtonStyle())
                    .disabled(vm.activeStorefrontTask != nil || vm.runtimePaths == nil)
                    .help("Open \(store.displayName) to install more games")
            }
            searchField
            sortMenu
        }
    }

    private var searchField: some View {
        let shape = RoundedRectangle(cornerRadius: DMRadius.sm + 1, style: .continuous)
        return HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DMColor.inkFaint)
            TextField("Search games", text: $vm.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($searchFocused)
                .onExitCommand { vm.searchText = ""; searchFocused = false }
            if !vm.searchText.isEmpty {
                Button {
                    vm.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundStyle(DMColor.inkFaint)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, DMSpacing.sm)
        .frame(width: 190, height: 26)
        .background(DMColor.surface, in: shape)
        .overlay(shape.strokeBorder(searchFocused ? DMColor.accent.opacity(0.6) : DMColor.hairline, lineWidth: 1))
        .help("Search your library (⌘F)")
    }

    private static func sortLabel(_ sort: LibrarySort) -> String {
        sort == .title ? "Name" : sort.rawValue
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort By", selection: $vm.librarySort) {
                ForEach(LibrarySort.allCases) { sort in
                    Label(Self.sortLabel(sort), systemImage: sort.systemImage).tag(sort)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.up.arrow.down").font(.system(size: 10, weight: .semibold))
                Text(Self.sortLabel(vm.librarySort))
            }
            .font(.system(size: 12, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(DMColor.inkMuted)
        .help("Sort: \(Self.sortLabel(vm.librarySort))")
    }

    // MARK: Empty (filtered)

    private var filteredEmptyState: some View {
        VStack(spacing: DMSpacing.md) {
            if let store = vm.activeStoreFilter, vm.searchText.isEmpty {
                StorefrontIcon(kind: store, size: 44)
                Text("No \(store.displayName) games yet")
                    .font(.headline)
                Text("Install games in \(store.displayName), then sync. They appear here ready to play.")
                    .font(.callout)
                    .foregroundStyle(DMColor.inkMuted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
                HStack(spacing: DMSpacing.sm) {
                    if vm.storefrontStatuses[store]?.canOpenClient == true {
                        Button("Open \(store.shortName)") { vm.openStorefront(store) }
                            .buttonStyle(DMPrimaryButtonStyle(large: true))
                    }
                    Button {
                        vm.scanLibrary()
                    } label: {
                        Label("Sync", systemImage: "arrow.clockwise")
                            .symbolEffect(.rotate, options: .repeating, isActive: vm.isScanning && !reduceMotion)
                    }
                    .buttonStyle(DMSecondaryButtonStyle(large: true))
                    .disabled(vm.isScanning)
                }
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(DMColor.inkFaint)
                Text(vm.filteredEmptyMessage)
                    .font(.headline)
                    .foregroundStyle(DMColor.inkMuted)
                    .multilineTextAlignment(.center)
                Button("Show All Games") { vm.clearFilters(); vm.selectLibraryHome() }
                    .buttonStyle(DMSecondaryButtonStyle(large: true))
            }
        }
        .padding(DMSpacing.xxl)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Poster card

struct GamePosterCard: View {
    @ObservedObject var vm: DirectMetalViewModel
    let entry: GameLibraryEntry
    let onSelect: (GameLibraryEntry) -> Void

    @State private var isHovering = false
    @State private var isPressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isSelected: Bool { vm.selectedID == entry.id }
    private var isRunning: Bool { vm.runningGameID == entry.id }
    private var playDisabled: Bool { vm.isRunning || vm.runtimePaths == nil }

    private var playHelpText: String {
        if vm.runtimePaths == nil { return "Runtime not installed" }
        if isRunning { return "\(entry.title) is currently running" }
        if vm.isRunning { return "Another game is currently running" }
        return "Play \(entry.title)"
    }

    /// Human subtitle: storefront + playtime (or "Ready to play"). No API / architecture jargon.
    private var subtitle: String {
        let play = LauncherStyle.playtimeText(entry.totalPlaySeconds) ?? "Ready to play"
        guard let store = StorefrontKind(storeSource: entry.storeSource) else { return play }
        return "\(store.cardLabel) · \(play)"
    }

    private var metadataHelpText: String {
        var parts: [String] = []
        if let playtime = LauncherStyle.playtimeText(entry.totalPlaySeconds) { parts.append(playtime) }
        parts.append(LauncherStyle.lastPlayedText(entry.lastPlayedUtc))
        if entry.playCount > 0 { parts.append("\(entry.playCount) play\(entry.playCount == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DMRadius.lg - 2, style: .continuous)
        let lifted = isHovering && !reduceMotion

        VStack(alignment: .leading, spacing: 0) {
            PosterArtwork(entry: entry, zoomed: lifted)
                .overlay { hoverScrim }
                .overlay(alignment: .bottomTrailing) { quickPlay.padding(DMSpacing.sm + 2) }
                .overlay(alignment: .topLeading) { favoriteToggle }
                .overlay(alignment: .topTrailing) { runningBadge }
                .clipped()

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DMColor.ink)
                    .lineLimit(1)
                    .help(entry.title)
                Text(subtitle)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(DMColor.inkMuted)
                .help(metadataHelpText)
            }
            .padding(.horizontal, DMSpacing.md)
            .padding(.vertical, DMSpacing.md - 2)
        }
        .background(DMColor.surface)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(isHovering ? DMColor.hairlineStrong : (isSelected ? DMColor.accent.opacity(0.55) : DMColor.hairline),
                               lineWidth: 1)
                .allowsHitTesting(false)
        )
        .dmSpecularRim(shape, isActive: isHovering)
        .shadow(color: .black.opacity(isHovering ? 0.16 : 0.04), radius: isHovering ? 12 : 3, y: isHovering ? 5 : 1)
        .scaleEffect(isPressed && !reduceMotion ? 0.985 : 1)
        .offset(y: lifted ? -2 : 0)
        .animation(reduceMotion ? nil : DMMotion.snappy, value: isHovering)
        .animation(reduceMotion ? nil : DMMotion.snappy, value: isPressed)
        .animation(reduceMotion ? nil : DMMotion.snappy, value: isSelected)
        .contentShape(shape)
        .onHover { isHovering = $0 }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in if !isPressed { isPressed = true } }
                .onEnded { _ in isPressed = false }
        )
        .onTapGesture {
            vm.selectedID = entry.id
            onSelect(entry)
        }
        .contextMenu { contextMenu }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(entry.title)
        .accessibilityHint("Opens the game page")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Overlays

    @ViewBuilder
    private var hoverScrim: some View {
        LinearGradient(colors: [.black.opacity(isHovering ? 0.10 : 0), .black.opacity(isHovering ? 0.45 : 0.12)],
                       startPoint: .top, endPoint: .bottom)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private var quickPlay: some View {
        if isHovering && !isRunning {
            Button {
                vm.play(entry)
            } label: {
                Label("Play", systemImage: "play.fill")
            }
            .buttonStyle(DMPrimaryButtonStyle())
            .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
            .disabled(playDisabled)
            .help(playHelpText)
            .environment(\.colorScheme, .dark)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var favoriteToggle: some View {
        if entry.isFavorite || isHovering {
            Button {
                vm.toggleFavorite(entry)
            } label: {
                Image(systemName: entry.isFavorite ? "star.fill" : "star")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolEffect(.bounce, value: entry.isFavorite)
                    .frame(width: 24, height: 24)
                    .background(.black.opacity(0.42), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(DMSpacing.sm)
            .help(entry.isFavorite ? "Remove from Favorites" : "Add to Favorites")
            .accessibilityLabel(entry.isFavorite ? "Remove \(entry.title) from Favorites" : "Add \(entry.title) to Favorites")
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var runningBadge: some View {
        if isRunning {
            HStack(spacing: 5) {
                DMLiveDot(size: 6)
                Text("Running")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, DMSpacing.sm)
            .padding(.vertical, DMSpacing.xs)
            .background(.black.opacity(0.55), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1))
            .environment(\.colorScheme, .dark)
            .padding(DMSpacing.sm)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var contextMenu: some View {
        Button { vm.play(entry) } label: { Label("Play", systemImage: "play.fill") }
            .disabled(playDisabled)
        Button {
            vm.selectedID = entry.id
            onSelect(entry)
        } label: { Label("Open Game Page", systemImage: "rectangle.portrait.and.arrow.right") }
        Button { vm.toggleFavorite(entry) } label: {
            Label(entry.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                  systemImage: entry.isFavorite ? "star.slash" : "star")
        }
        Divider()
        Button { vm.createGameShortcut(entry) } label: { Label("Create Dock Shortcut", systemImage: "arrow.up.forward.app") }
        Button { vm.revealInFinder(entry) } label: { Label("Reveal in Finder", systemImage: "folder") }
        Divider()
        Button(role: .destructive) {
            vm.selectedID = entry.id
            vm.showRemoveConfirm = true
        } label: { Label("Remove from Library…", systemImage: "trash") }
    }
}

// MARK: - 16:9 poster artwork

/// Wide store art fills the 16:9 frame (with a 1.02x hover zoom inside its clip); square icons sit
/// centred on a quiet neutral ground instead of a tinted wash.
private struct PosterArtwork: View {
    let entry: GameLibraryEntry
    let zoomed: Bool

    var body: some View {
        Color.clear
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .background {
                LinearGradient(colors: [DMColor.surfaceRaised, DMColor.surface], startPoint: .top, endPoint: .bottom)
            }
            .overlay {
                ArtworkImageReader(entry: entry, style: .banner) { image in
                    if let image, image.size.width > image.size.height * 1.3 {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .scaleEffect(zoomed ? 1.02 : 1)
                    } else {
                        GameArtworkView(entry: entry, style: .banner, size: 60)
                            .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                            .scaleEffect(zoomed ? 1.02 : 1)
                    }
                }
            }
            .overlay(alignment: .bottom) { DMHairline() }
            .clipped()
    }
}

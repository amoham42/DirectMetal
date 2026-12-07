import AppKit
import SwiftUI

// Single-screen pastel Games library (no tabs, no redundant badges or filler text).
// Real game icons stay untouched; Trazo stickers accent surrounding UI elements.

// MARK: - Empty-state text (pure, unit-tested)

enum LibraryEmptyState {
    static func hasActiveFilters(query: String, filter: LibraryFilter, collectionID: String?) -> Bool {
        filter != .all || collectionID != nil || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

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

// MARK: - Single-Screen Library View

struct GamePosterGridView: View {
    @ObservedObject var vm: DirectMetalViewModel
    let onSelect: (GameLibraryEntry) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let gridColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 255, maximum: 320), spacing: 20),
    ]

    init(vm: DirectMetalViewModel, onSelect: @escaping (GameLibraryEntry) -> Void = { _ in }) {
        self.vm = vm
        self.onSelect = onSelect
    }

    private var sectionTitle: String {
        if let col = vm.activeCollection { return col.name }
        if let store = vm.activeStoreFilter { return store.displayName }
        if vm.libraryFilter == .favorites { return "Favorites" }
        return "Games"
    }

    /// Only show filter pills when there is actually something to filter (favorites, a connected store with games, or collections).
    private var showFilters: Bool {
        let hasFavs = vm.library.contains(where: \.isFavorite)
        let hasStoreGames = StorefrontKind.allCases.contains { vm.storeGameCount($0) > 0 }
        return hasFavs || hasStoreGames || !vm.collections.isEmpty || vm.isFiltering
    }

    var body: some View {
        Group {
            if vm.library.isEmpty && vm.isScanning && !vm.isFiltering {
                LibrarySyncSkeletonView()
                    .padding(.top, DMLayout.topChromeHeight + 8)
            } else if vm.library.isEmpty && !vm.isFiltering {
                StorefrontHubView(vm: vm)
            } else {
                shelf
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var shelf: some View {
        let entries = vm.filteredLibrary
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if vm.runtimePaths == nil {
                    RuntimeSetupCard(vm: vm)
                }

                headerBar

                if showFilters {
                    filterPillBar
                }

                if entries.isEmpty {
                    filteredEmptyState
                } else {
                    LazyVGrid(columns: Self.gridColumns, spacing: 20) {
                        ForEach(entries) { entry in
                            CleanGameCard(vm: vm, entry: entry, onOpen: onSelect)
                                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
                        }
                    }
                    .animation(reduceMotion ? nil : DMMotion.gentle, value: entries.map(\.id))
                }
            }
            .padding(.horizontal, DMSpacing.gutter)
            .padding(.top, DMLayout.topChromeHeight + 20)
            .padding(.bottom, 56)
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: DMSpacing.md) {
            HStack(spacing: 10) {
                TrazoStickerView(sticker: vm.libraryFilter == .favorites ? .heartBurst : .sparkleFour, size: 26, interactive: true)
                Text(sectionTitle)
                    .font(DMFont.pageTitle)
                    .foregroundStyle(DMColor.ink)
                    .lineLimit(1)
            }
            Spacer(minLength: DMSpacing.sm)
            if vm.library.count > 1 {
                sortMenu
            }
        }
    }

    private var filterPillBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterPill("All", pastel: .periwinkle,
                           active: vm.activeStoreFilter == nil && vm.activeCollectionID == nil && vm.libraryFilter == .all) {
                    vm.activeStoreFilter = nil
                    vm.activeCollectionID = nil
                    vm.libraryFilter = .all
                }

                if vm.library.contains(where: \.isFavorite) || vm.libraryFilter == .favorites {
                    filterPill("Favorites", sticker: .solidStar, pastel: .butter, active: vm.libraryFilter == .favorites) {
                        vm.activeStoreFilter = nil
                        vm.activeCollectionID = nil
                        vm.libraryFilter = vm.libraryFilter == .favorites ? .all : .favorites
                    }
                }

                ForEach(StorefrontKind.allCases.filter { vm.storeGameCount($0) > 0 || vm.activeStoreFilter == $0 }) { kind in
                    let active = vm.activeStoreFilter == kind
                    filterPill(kind.cardLabel, sticker: kind.trazoSticker, pastel: kind.pastel, active: active) {
                        vm.activeCollectionID = nil
                        vm.libraryFilter = .all
                        vm.activeStoreFilter = active ? nil : kind
                    }
                }

                ForEach(vm.collections) { col in
                    let active = vm.activeCollectionID == col.id
                    filterPill(col.name, pastel: .lavender, active: active) {
                        vm.activeStoreFilter = nil
                        vm.libraryFilter = .all
                        vm.activeCollectionID = active ? nil : col.id
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func filterPill(_ title: String, sticker: TrazoSticker? = nil, pastel: DMPastel,
                            active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : DMMotion.snappy) { action() }
        } label: {
            HStack(spacing: 5) {
                if let sticker { TrazoStickerView(sticker: sticker, size: 14) }
                Text(title)
                    .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? pastel.ink : DMColor.ink)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(active ? pastel.fill : DMColor.surface, in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).strokeBorder(active ? pastel.border : DMColor.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private static func sortLabel(_ sort: LibrarySort) -> String {
        sort == .title ? "Name" : sort.rawValue
    }

    private var sortMenu: some View {
        DMGlassPillMenu(title: Self.sortLabel(vm.librarySort), systemImage: "arrow.up.arrow.down", height: 32, helpText: "Sort games") {
            Picker("Sort By", selection: $vm.librarySort) {
                ForEach(LibrarySort.allCases) { sort in
                    Label(Self.sortLabel(sort), systemImage: sort.systemImage).tag(sort)
                }
            }
            .pickerStyle(.inline)
        }
    }

    private var filteredEmptyState: some View {
        DMCard(padding: DMSpacing.xxl, radius: DMRadius.container) {
            VStack(spacing: DMSpacing.md) {
                TrazoStickerView(sticker: .littleGreenAlien, size: 46)
                Text(vm.filteredEmptyMessage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DMColor.ink)
                Button("Show All") { vm.clearFilters() }
                    .buttonStyle(DMSecondaryButtonStyle())
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Minimal Pastel Game Card (icon + title + Play, zero filler text)

struct CleanGameCard: View {
    @ObservedObject var vm: DirectMetalViewModel
    let entry: GameLibraryEntry
    let onOpen: (GameLibraryEntry) -> Void

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isRunning: Bool { vm.runningGameID == entry.id }
    private var isInstalling: Bool { vm.installingGameID == entry.id }
    private var isActive: Bool { isRunning || isInstalling }
    private var isBusyOther: Bool {
        (vm.isRunning && !isRunning) || (vm.installingGameID != nil && !isInstalling) || vm.runtimePaths == nil
    }

    /// Only show a subtitle when there is real playtime or a connected storefront.
    private var realSubtitle: String? {
        if let pt = LauncherStyle.playtimeText(entry.totalPlaySeconds) { return pt }
        if let store = StorefrontKind(storeSource: entry.storeSource)?.cardLabel { return store }
        return nil
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DMRadius.container, style: .continuous)
        let lifted = hovering && !reduceMotion

        Color.clear
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                ArtworkImageReader(entry: entry, style: .banner) { bannerImage in
                    let hasWideArt = bannerImage.map(GameArtworkManager.isWideArtwork) ?? false
                    let titleColor: Color = hasWideArt ? .white : DMColor.ink
                    let subtitleColor: Color = hasWideArt ? .white.opacity(0.78) : DMColor.inkMuted
                    let playFill: Color = hasWideArt ? .white : DMColor.ctaFill
                    let playInk: Color = hasWideArt ? Color(white: 0.08) : DMColor.ctaInk

                    ZStack(alignment: .bottomLeading) {
                        CinematicGameBackdrop(entry: entry, isHero: false, usesPreloadedBanner: true, preloadedBanner: bannerImage)
                            .scaleEffect(lifted ? 1.03 : 1.0)
                            .animation(reduceMotion ? nil : DMMotion.snappy, value: lifted)

                        // When offline and no wide cover art exists, center the crisp game icon in the upper stage
                        // so the card looks deliberate instead of blank.
                        if !hasWideArt {
                            VStack {
                                Spacer(minLength: 8)
                                GameArtworkView(entry: entry, style: .icon, size: 54)
                                    .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                                Spacer(minLength: 48)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .allowsHitTesting(false)
                        }

                        // Favorite star only on hover or when starred
                        VStack {
                            HStack {
                                if hovering || entry.isFavorite {
                                    Button { vm.toggleFavorite(entry) } label: {
                                        Image(systemName: entry.isFavorite ? "star.fill" : "star")
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(entry.isFavorite ? DMPastel.butter.ink : (hasWideArt ? .white : DMColor.ink))
                                            .symbolEffect(.bounce, value: entry.isFavorite)
                                            .frame(width: 28, height: 28)
                                            .background(hasWideArt ? AnyShapeStyle(Color.black.opacity(0.38)) : AnyShapeStyle(.ultraThinMaterial),
                                                        in: Circle())
                                            .overlay(Circle().strokeBorder(Color.white.opacity(hasWideArt ? 0.25 : 0.45), lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                }
                                Spacer()
                                if isRunning {
                                    DMStatusDot(tone: .success, size: 8, pulsing: true)
                                        .padding(7)
                                        .background(.ultraThinMaterial, in: Circle())
                                }
                            }
                            Spacer()
                        }
                        .padding(11)

                        HStack(spacing: 11) {
                            if hasWideArt {
                                ArtworkImageReader(entry: entry, style: .icon) { iconImage in
                                    if let iconImage, !GameArtworkManager.isWideArtwork(iconImage) {
                                        Image(nsImage: iconImage)
                                            .resizable()
                                            .interpolation(.high)
                                            .aspectRatio(contentMode: .fill)
                                            .frame(width: 38, height: 38)
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                                            .shadow(color: .black.opacity(0.30), radius: 6, y: 2)
                                    }
                                }
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title)
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(titleColor)
                                    .shadow(color: hasWideArt ? .black.opacity(0.45) : .clear, radius: 4, y: 1)
                                    .lineLimit(1)
                                if let sub = realSubtitle {
                                    Text(sub)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(subtitleColor)
                                        .shadow(color: hasWideArt ? .black.opacity(0.35) : .clear, radius: 3, y: 1)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 4)
                            if hovering || isActive {
                                Button { vm.play(entry) } label: {
                                    HStack(spacing: 5) {
                                        if isActive {
                                            ProgressView().controlSize(.mini).tint(playInk)
                                            Text(isInstalling ? "Opening…" : "Launching…")
                                                .font(.system(size: 11.5, weight: .semibold))
                                        } else {
                                            Image(systemName: entry.primaryActionSystemImage)
                                                .font(.system(size: 9.5, weight: .bold))
                                            Text(entry.primaryActionTitle)
                                                .font(.system(size: 12, weight: .semibold))
                                        }
                                    }
                                    .foregroundStyle(playInk)
                                    .padding(.horizontal, 12)
                                    .frame(height: 28)
                                    .background(playFill, in: Capsule(style: .continuous))
                                    .opacity(isBusyOther ? 0.58 : 1.0)
                                }
                                .buttonStyle(.plain)
                                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                            }
                        }
                        .padding(12)
                    }
                }
            }
            .clipShape(shape)
            .overlay(DMSpecularRim(cornerRadius: DMRadius.container, emphasized: hovering))
            .shadow(color: .black.opacity(hovering ? 0.14 : 0.05), radius: hovering ? 14 : 5, y: hovering ? 6 : 2)
            .scaleEffect(lifted ? 1.015 : 1.0)
            .offset(y: lifted ? -2 : 0)
            .animation(reduceMotion ? nil : DMMotion.snappy, value: hovering)
            .animation(reduceMotion ? nil : DMMotion.snappy, value: isActive)
            .contentShape(shape)
            .onHover { hovering = $0 }
            .onTapGesture { onOpen(entry) }
            .contextMenu {
                Button(entry.primaryActionTitle) { vm.play(entry) }
                Button(entry.isFavorite ? "Remove from Favorites" : "Add to Favorites") { vm.toggleFavorite(entry) }
                Divider()
                Button("Show in Finder") { vm.revealInFinder(entry) }
                Button("Remove…", role: .destructive) {
                    vm.selectedID = entry.id
                    vm.showRemoveConfirm = true
                }
            }
    }
}

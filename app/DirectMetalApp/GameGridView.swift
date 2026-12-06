import AppKit
import SwiftUI

// Apple Games "Library" tab: full-width pastel catalog with top Liquid Glass filter pills
// (All Games, Favorites, Steam, Epic, GOG, Collections), Sort pill, rotating Sync circle,
// and a responsive 16:9 landscape card grid.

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

// MARK: - Library Grid View

struct GamePosterGridView: View {
    @ObservedObject var vm: DirectMetalViewModel
    let onSelect: (GameLibraryEntry) -> Void

    @AppStorage("DirectMetal.hideStoreQuickConnect") private var hideQuickConnect = false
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
        switch vm.libraryFilter {
        case .all: return "Library"
        case .favorites: return "Favorites"
        default: return "\(vm.libraryFilter.rawValue) Games"
        }
    }

    private var showQuickConnect: Bool {
        !hideQuickConnect && vm.activeStoreFilter == nil && vm.connectedPrimaryStoreCount < 2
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
                headerBar(count: entries.count)
                filterPillBar

                if showQuickConnect {
                    StorefrontQuickConnectStrip(vm: vm) { hideQuickConnect = true }
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                }

                if entries.isEmpty {
                    filteredEmptyState
                } else {
                    LazyVGrid(columns: Self.gridColumns, spacing: 20) {
                        ForEach(entries) { entry in
                            AppleGamesWideCard(vm: vm, entry: entry, onOpen: onSelect)
                                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
                        }
                    }
                    .animation(reduceMotion ? nil : DMMotion.gentle, value: entries.map(\.id))
                }
            }
            .padding(.horizontal, DMSpacing.gutter)
            .padding(.top, DMLayout.topChromeHeight + 18)
            .padding(.bottom, 76)
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    // MARK: Header & Filter Bar

    private func headerBar(count: Int) -> some View {
        HStack(alignment: .center, spacing: DMSpacing.md) {
            HStack(alignment: .center, spacing: 10) {
                TrazoStickerView(sticker: vm.libraryFilter == .favorites ? .heartBurst : .sparkleFour, size: 28, interactive: true)
                Text(sectionTitle)
                    .font(DMFont.pageTitle)
                    .foregroundStyle(DMColor.ink)
                    .lineLimit(1)
                Text("\(count)")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(DMPastel.periwinkle.ink)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(DMPastel.periwinkle.fill, in: Capsule(style: .continuous))
                    .overlay(Capsule(style: .continuous).strokeBorder(DMPastel.periwinkle.border, lineWidth: 1))
            }
            Spacer(minLength: DMSpacing.sm)
            if let store = vm.activeStoreFilter, vm.storefrontStatuses[store]?.canOpenClient == true {
                Button("Open \(store.shortName)") { vm.openStorefront(store) }
                    .buttonStyle(DMSecondaryButtonStyle())
                    .disabled(vm.activeStorefrontTask != nil || vm.runtimePaths == nil)
            }
            sortMenu
            syncButton
        }
    }

    private var filterPillBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                glassFilterPill(
                    title: "All Games",
                    count: vm.library.count,
                    pastel: .periwinkle,
                    active: vm.activeStoreFilter == nil && vm.activeCollectionID == nil && vm.libraryFilter == .all
                ) {
                    vm.activeStoreFilter = nil
                    vm.activeCollectionID = nil
                    vm.libraryFilter = .all
                }

                let favCount = vm.library.reduce(0) { $0 + ($1.isFavorite ? 1 : 0) }
                glassFilterPill(
                    title: "Favorites",
                    sticker: .solidStar,
                    count: favCount,
                    pastel: .butter,
                    active: vm.libraryFilter == .favorites && vm.activeStoreFilter == nil && vm.activeCollectionID == nil
                ) {
                    vm.activeStoreFilter = nil
                    vm.activeCollectionID = nil
                    vm.libraryFilter = vm.libraryFilter == .favorites ? .all : .favorites
                }

                ForEach(StorefrontKind.allCases.filter { $0.isPrimary || vm.isStorefrontConnected($0) }) { kind in
                    let active = vm.activeStoreFilter == kind
                    glassFilterPill(
                        title: kind.cardLabel,
                        sticker: kind.trazoSticker,
                        count: vm.storeGameCount(kind),
                        pastel: kind.pastel,
                        active: active
                    ) {
                        vm.activeCollectionID = nil
                        vm.libraryFilter = .all
                        vm.activeStoreFilter = active ? nil : kind
                    }
                }

                ForEach(vm.collections) { col in
                    let active = vm.activeCollectionID == col.id
                    let count = col.gameIDs.filter { id in vm.library.contains(where: { $0.id == id }) }.count
                    glassFilterPill(
                        title: col.name,
                        count: count,
                        pastel: .lavender,
                        active: active
                    ) {
                        vm.activeStoreFilter = nil
                        vm.libraryFilter = .all
                        vm.activeCollectionID = active ? nil : col.id
                    }
                }

                Button { vm.openCollectionsManager() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus").font(.system(size: 10.5, weight: .bold))
                        Text("Collection").font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(DMColor.inkMuted)
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .background(DMColor.surface, in: Capsule(style: .continuous))
                    .overlay(Capsule(style: .continuous).strokeBorder(DMColor.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("Create or manage collections (⇧⌘C)")
            }
            .padding(.vertical, 2)
        }
    }

    private func glassFilterPill(title: String, sticker: TrazoSticker? = nil, count: Int,
                                 pastel: DMPastel, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : DMMotion.snappy) { action() }
        } label: {
            HStack(spacing: 6) {
                if let sticker {
                    TrazoStickerView(sticker: sticker, size: 15)
                }
                Text(title)
                    .font(.system(size: 12.5, weight: active ? .bold : .medium, design: .rounded))
                    .foregroundStyle(active ? pastel.ink : DMColor.ink)
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(active ? pastel.ink.opacity(0.85) : DMColor.inkFaint)
                }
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
        Menu {
            Picker("Sort By", selection: $vm.librarySort) {
                ForEach(LibrarySort.allCases) { sort in
                    Label(Self.sortLabel(sort), systemImage: sort.systemImage).tag(sort)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.arrow.down").font(.system(size: 10.5, weight: .semibold))
                Text(Self.sortLabel(vm.librarySort))
            }
            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
            .foregroundStyle(DMColor.ink)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(DMColor.surface, in: Capsule(style: .continuous))
            .overlay(DMSpecularCapsuleRim())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var syncButton: some View {
        Button { vm.scanLibrary() } label: {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(vm.isScanning ? DMColor.accent : DMColor.ink)
                .symbolEffect(.rotate, isActive: vm.isScanning && !reduceMotion)
                .frame(width: 30, height: 30)
                .background(DMColor.surface, in: Circle())
                .overlay(Circle().strokeBorder(DMColor.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(vm.isScanning)
        .help("Sync games from connected stores (⌘R)")
    }

    // MARK: Empty (filtered)

    private var filteredEmptyState: some View {
        DMCard(padding: DMSpacing.xxl, radius: DMRadius.container, tint: .lavender) {
            VStack(spacing: DMSpacing.md) {
                if let store = vm.activeStoreFilter, vm.searchText.isEmpty {
                    TrazoStickerBadge(sticker: store.trazoSticker, pastel: store.pastel, size: 54)
                    Text("No \(store.displayName) games yet")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                    Text("Install games inside \(store.displayName) — they appear here automatically ready to play.")
                        .font(.callout)
                        .foregroundStyle(DMColor.inkMuted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)
                    HStack(spacing: DMSpacing.sm) {
                        if vm.storefrontStatuses[store]?.canOpenClient == true {
                            Button("Open \(store.shortName)") { vm.openStorefront(store) }
                                .buttonStyle(DMPrimaryButtonStyle(large: true))
                        } else {
                            Button("Connect \(store.shortName)") { vm.connectStorefront(store) }
                                .buttonStyle(DMPrimaryButtonStyle(large: true))
                        }
                        Button("Sync") { vm.scanLibrary() }
                            .buttonStyle(DMSecondaryButtonStyle(large: true))
                            .disabled(vm.isScanning)
                    }
                } else {
                    TrazoStickerView(sticker: .littleGreenAlien, size: 50)
                    Text(vm.filteredEmptyMessage)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(DMColor.ink)
                        .multilineTextAlignment(.center)
                    Button("Show All Games") { vm.clearFilters() }
                        .buttonStyle(DMSecondaryButtonStyle(large: true))
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

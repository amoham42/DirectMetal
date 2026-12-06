import AppKit
import SwiftUI

// Editorial poster gallery for the DirectMetal library. Cards share the design system in
// DirectMetalTheme.swift and the artwork loader / metadata helpers in LauncherComponents.swift.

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

// MARK: - Poster gallery grid

struct GamePosterGridView: View {
    @ObservedObject var vm: DirectMetalViewModel
    let onSelect: (GameLibraryEntry) -> Void

    private static let gridColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 220, maximum: 290), spacing: DMSpacing.lg),
    ]

    init(vm: DirectMetalViewModel, onSelect: @escaping (GameLibraryEntry) -> Void = { _ in }) {
        self.vm = vm
        self.onSelect = onSelect
    }

    private var hasActiveFilters: Bool { vm.hasActiveLibraryFilters }

    private var filteredEmptyMessage: String { vm.filteredEmptyMessage }

    var body: some View {
        let entries = vm.filteredLibrary
        Group {
            if entries.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: DMSpacing.md) {
                        DMSectionHeader(title: hasActiveFilters ? "Showing \(entries.count) of \(vm.library.count)" : "Library · \(entries.count)",
                                        systemImage: "square.grid.2x2") {
                            if hasActiveFilters {
                                Button("Clear Filters") { vm.clearFilters() }
                                    .buttonStyle(.borderless)
                                    .foregroundStyle(DMColor.accent)
                            }
                        }
                        LazyVGrid(columns: Self.gridColumns, spacing: DMSpacing.lg + 2) {
                            ForEach(entries) { entry in
                                GamePosterCard(vm: vm, entry: entry, onSelect: onSelect)
                            }
                        }
                    }
                    .padding(DMSpacing.xl)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Library")
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: DMSpacing.md) {
            if vm.library.isEmpty {
                if vm.isScanning {
                    ProgressView().controlSize(.regular)
                    Text("Scanning your library…")
                        .font(.headline)
                        .foregroundStyle(DMColor.inkMuted)
                } else {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(DMColor.inkFaint)
                    Text("No games yet")
                        .font(.title3.weight(.semibold))
                    Text("Scan your prefixes and Steam libraries, or drop a Windows .exe anywhere on the window.")
                        .font(.callout)
                        .foregroundStyle(DMColor.inkMuted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 360)
                    HStack(spacing: DMSpacing.sm) {
                        Button {
                            vm.scanLibrary()
                        } label: {
                            Label("Scan Library", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(DMPrimaryButtonStyle(large: true))
                        .disabled(vm.isScanning)
                        Button {
                            vm.openAddPanel()
                        } label: {
                            Label("Add Windows .exe…", systemImage: "plus")
                        }
                        .buttonStyle(DMSecondaryButtonStyle(large: true))
                    }
                    .padding(.top, DMSpacing.xs)
                }
            } else {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(DMColor.inkFaint)
                Text(filteredEmptyMessage)
                    .font(.headline)
                    .foregroundStyle(DMColor.inkMuted)
                    .multilineTextAlignment(.center)
                if hasActiveFilters {
                    Button {
                        vm.clearFilters()
                    } label: {
                        Label("Clear Filters", systemImage: "xmark")
                    }
                    .buttonStyle(DMSecondaryButtonStyle(large: true))
                    .padding(.top, DMSpacing.xxs)
                }
            }
        }
        .padding(DMSpacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Poster card

struct GamePosterCard: View {
    @ObservedObject var vm: DirectMetalViewModel
    let entry: GameLibraryEntry
    let onSelect: (GameLibraryEntry) -> Void

    @State private var isHovering = false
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
                HStack(spacing: DMSpacing.sm) {
                    Text(LauncherStyle.compactMetadata(for: entry, includeAPI: true))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    if entry.launchUpscaleMode != nil || !entry.detectedUpscalers.isEmpty {
                        Text("MetalFX").foregroundStyle(DMColor.accent)
                    }
                }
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
            shape.strokeBorder(isSelected ? DMColor.accent : (isHovering ? DMColor.hairlineStrong : DMColor.hairline),
                               lineWidth: isSelected ? 2 : 1)
                .allowsHitTesting(false)
        )
        .shadow(color: .black.opacity(isHovering ? 0.16 : 0.04), radius: isHovering ? 12 : 3, y: isHovering ? 5 : 1)
        .offset(y: lifted ? -2 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isHovering)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isSelected)
        .contentShape(shape)
        .onHover { isHovering = $0 }
        .onTapGesture(count: 2) {
            vm.selectedID = entry.id
            onSelect(entry)
        }
        .onTapGesture(count: 1) {
            vm.selectedID = entry.id
        }
        .contextMenu { contextMenu }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(entry.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
        if (isHovering || isSelected) && !isRunning {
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
                    .frame(width: 24, height: 24)
                    .background(.black.opacity(0.42), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(DMSpacing.sm)
            .help(entry.isFavorite ? "Remove from Favorites" : "Pin to Favorites")
            .accessibilityLabel(entry.isFavorite ? "Remove \(entry.title) from Favorites" : "Pin \(entry.title) to Favorites")
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var runningBadge: some View {
        if isRunning {
            HStack(spacing: 5) {
                DMStatusDot(tone: .success, size: 6)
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
        } label: { Label("Configure…", systemImage: "slider.horizontal.3") }
        Button { vm.toggleFavorite(entry) } label: {
            Label(entry.isFavorite ? "Remove from Favorites" : "Pin to Favorites",
                  systemImage: entry.isFavorite ? "star.slash" : "star")
        }
        Divider()
        Button { vm.createGameShortcut(entry) } label: { Label("Create Shortcut", systemImage: "arrow.up.forward.app") }
        Button { vm.revealInFinder(entry) } label: { Label("Reveal in Finder", systemImage: "folder") }
        Button { vm.reinspect(entry) } label: { Label("Re-inspect PE", systemImage: "doc.viewfinder") }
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

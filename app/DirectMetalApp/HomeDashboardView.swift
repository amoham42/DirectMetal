import AppKit
import SwiftUI

// Apple Games "Home" tab (default landing view):
// 1. Full-bleed edge-to-edge Cinematic Hero Banner Carousel (bleeding behind the floating glass tab bar)
// 2. "Continue Playing >" horizontal bleeding 16:9 landscape shelf with squircle icons & hover Play pills
// 3. "Your Stores >" pastel Storefront quick-connect strip with Trazo wax-crayon stickers
// 4. "All Games >" compact 2-row App Store / Apple Games squircle lockup shelf

struct HomeDashboardView: View {
    @ObservedObject var vm: DirectMetalViewModel
    let onOpenGame: (GameLibraryEntry) -> Void
    let onOpenLibrary: () -> Void
    let onOpenStores: () -> Void

    @State private var heroIndex = 0
    @State private var heroHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var recentGames: [GameLibraryEntry] {
        LibrarySort.recent.sorted(vm.library)
    }

    private var heroGames: [GameLibraryEntry] {
        Array(recentGames.prefix(5))
    }

    private var safeHeroIndex: Int {
        guard !heroGames.isEmpty else { return 0 }
        return min(max(heroIndex, 0), heroGames.count - 1)
    }

    var body: some View {
        Group {
            if vm.library.isEmpty && vm.isScanning {
                LibrarySyncSkeletonView()
                    .padding(.top, DMLayout.topChromeHeight + 8)
            } else if vm.library.isEmpty {
                StorefrontHubView(vm: vm)
            } else {
                dashboardScroll
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var dashboardScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                if vm.runtimePaths == nil {
                    RuntimeSetupCard(vm: vm)
                        .padding(.horizontal, DMSpacing.gutter)
                        .padding(.top, DMLayout.topChromeHeight + 12)
                }

                if let featured = heroGames[safe: safeHeroIndex] {
                    heroBanner(featured)
                }

                // Row 1: Continue Playing (16:9 Apple Games landscape cards)
                continuePlayingShelf

                // Row 2: Connected Stores (1-click Steam, Epic, GOG, Battle.net, Ubisoft)
                storesShelf

                // Row 3: All Games (Apple Games 2-row squircle lockup shelf)
                allGamesLockupShelf
            }
            .padding(.bottom, 76)
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    // MARK: Full-Bleed Cinematic Hero Banner

    private func heroBanner(_ e: GameLibraryEntry) -> some View {
        let isRunning = vm.runningGameID == e.id
        let storeLabel = StorefrontKind(storeSource: e.storeSource)?.cardLabel ?? "Installed on Mac"
        let subtitle: String = {
            if let pt = LauncherStyle.playtimeText(e.totalPlaySeconds) {
                return "\(storeLabel) · \(pt)"
            }
            if e.lastPlayedUtc != nil {
                return "\(storeLabel) · \(LauncherStyle.lastPlayedText(e.lastPlayedUtc))"
            }
            return "\(storeLabel) · Ready to play on Apple Silicon"
        }()

        return ZStack(alignment: .bottomLeading) {
            CinematicGameBackdrop(entry: e, isHero: true)
                .id(e.id)
                .transition(.opacity)

            // Bottom-left Apple Games lockup
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    GameArtworkView(entry: e, style: .icon, size: 52)
                        .shadow(color: .black.opacity(0.24), radius: 10, y: 4)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            TrazoStickerView(sticker: e.playCount > 0 ? .crownRays : .sparkleFour, size: 16)
                            Text(e.playCount > 0 ? "CONTINUE PLAYING" : "READY TO PLAY")
                                .font(DMFont.eyebrow)
                                .tracking(1.0)
                                .foregroundStyle(DMColor.inkMuted)
                        }
                        Text(e.title)
                            .font(DMFont.heroTitle)
                            .foregroundStyle(DMColor.ink)
                            .lineLimit(1)
                    }
                }

                Text(subtitle)
                    .font(.system(size: 14.5, weight: .medium, design: .rounded))
                    .foregroundStyle(DMColor.inkMuted)
                    .lineLimit(1)

                HStack(spacing: 12) {
                    Button { vm.play(e) } label: {
                        HStack(spacing: 7) {
                            if isRunning {
                                ProgressView().controlSize(.small).tint(DMColor.ctaInk)
                            } else {
                                Image(systemName: "play.fill").font(.system(size: 12, weight: .bold))
                            }
                            Text(isRunning ? "Playing…" : "Play")
                        }
                        .frame(minWidth: 84)
                    }
                    .buttonStyle(DMPrimaryButtonStyle(large: true))
                    .disabled(vm.isRunning || vm.runtimePaths == nil)

                    Button { onOpenGame(e) } label: {
                        Text("View Game")
                    }
                    .buttonStyle(DMSecondaryButtonStyle(large: true))

                    Button { vm.toggleFavorite(e) } label: {
                        Image(systemName: e.isFavorite ? "star.fill" : "star")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(e.isFavorite ? DMPastel.butter.ink : DMColor.ink)
                            .symbolEffect(.bounce, value: e.isFavorite)
                            .frame(width: 38, height: 38)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(LinearGradient(colors: [DMColor.specularTop, DMColor.specularBottom],
                                                                          startPoint: .top, endPoint: .bottom), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help(e.isFavorite ? "Remove from Favorites" : "Add to Favorites")
                }
            }
            .padding(.horizontal, DMSpacing.gutter)
            .padding(.bottom, 26)
            .frame(maxWidth: 640, alignment: .leading)

            // Carousel pagination dots (bottom-trailing)
            if heroGames.count > 1 {
                HStack(spacing: 6) {
                    ForEach(Array(heroGames.enumerated()), id: \.offset) { idx, _ in
                        let active = idx == safeHeroIndex
                        Button {
                            withAnimation(reduceMotion ? nil : DMMotion.smooth) { heroIndex = idx }
                        } label: {
                            Capsule(style: .continuous)
                                .fill(active ? DMColor.ink : DMColor.inkFaint.opacity(0.45))
                                .frame(width: active ? 20 : 7, height: 7)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, DMSpacing.gutter)
                .padding(.bottom, 30)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }

            // Hover carousel chevrons
            if heroGames.count > 1 && heroHovering {
                HStack {
                    heroChevron("chevron.left") {
                        withAnimation(reduceMotion ? nil : DMMotion.smooth) {
                            heroIndex = (safeHeroIndex - 1 + heroGames.count) % heroGames.count
                        }
                    }
                    Spacer()
                    heroChevron("chevron.right") {
                        withAnimation(reduceMotion ? nil : DMMotion.smooth) {
                            heroIndex = (safeHeroIndex + 1) % heroGames.count
                        }
                    }
                }
                .padding(.horizontal, 16)
                .frame(maxHeight: .infinity, alignment: .center)
                .transition(.opacity)
            }
        }
        .frame(height: 332)
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : DMMotion.smooth, value: safeHeroIndex)
        .onHover { heroHovering = $0 }
    }

    private func heroChevron(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(DMColor.ink)
                .frame(width: 34, height: 34)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(DMColor.specularTop.opacity(0.5), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: Row 1 — Continue Playing (16:9 Bleeding Carousel)

    private var continuePlayingShelf: some View {
        VStack(alignment: .leading, spacing: 14) {
            shelfHeader("Continue Playing", sticker: .crownRays, actionTitle: "See All") {
                onOpenLibrary()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(recentGames) { entry in
                        AppleGamesWideCard(vm: vm, entry: entry, width: 316, onOpen: onOpenGame)
                    }
                }
                .padding(.horizontal, DMSpacing.gutter)
                .padding(.vertical, 6)
            }
        }
    }

    // MARK: Row 2 — Your Stores (Pastel Storefront Strip)

    private var storesShelf: some View {
        VStack(alignment: .leading, spacing: 14) {
            shelfHeader("Your Game Stores", sticker: .gameRewardChest, actionTitle: "Manage") {
                onOpenStores()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(StorefrontKind.allCases) { kind in
                        homeStorePillCard(kind)
                    }
                }
                .padding(.horizontal, DMSpacing.gutter)
                .padding(.vertical, 4)
            }
        }
    }

    private func homeStorePillCard(_ kind: StorefrontKind) -> some View {
        let connected = vm.isStorefrontConnected(kind)
        let working = vm.activeStorefrontTask == kind
        let count = vm.storeGameCount(kind)
        let shape = RoundedRectangle(cornerRadius: DMRadius.container, style: .continuous)

        return HStack(spacing: 12) {
            TrazoStickerBadge(sticker: kind.trazoSticker, pastel: kind.pastel, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.displayName)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(DMColor.ink)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    DMStatusDot(tone: connected ? .success : .neutral, size: 6, pulsing: working)
                    Text(working ? "Opening…" : (connected ? (count > 0 ? "\(count) games" : "Connected") : "Tap to connect"))
                        .font(DMFont.rowCaption)
                        .foregroundStyle(DMColor.inkMuted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            Button(connected ? "Open" : "Connect") {
                if connected {
                    vm.openStorefront(kind)
                } else {
                    vm.connectStorefront(kind)
                }
            }
            .buttonStyle(DMSecondaryButtonStyle())
            .disabled(vm.activeStorefrontTask != nil || vm.runtimePaths == nil)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 268)
        .background(DMColor.surface, in: shape)
        .overlay(DMSpecularRim(cornerRadius: DMRadius.container))
        .dmHoverLift(cornerRadius: DMRadius.container)
    }

    // MARK: Row 3 — All Games Compact Squircle Lockups

    private var allGamesLockupShelf: some View {
        let sorted = LibrarySort.title.sorted(vm.library)
        let columns = stride(from: 0, to: sorted.count, by: 2).map { idx in
            Array(sorted[idx..<min(idx + 2, sorted.count)])
        }

        return VStack(alignment: .leading, spacing: 14) {
            shelfHeader("All Games", sticker: .gameMintGem, actionTitle: "Library") {
                onOpenLibrary()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 20) {
                    ForEach(Array(columns.enumerated()), id: \.offset) { _, pair in
                        VStack(spacing: 0) {
                            ForEach(Array(pair.enumerated()), id: \.element.id) { rowIdx, entry in
                                compactLockupRow(entry)
                                if rowIdx == 0 && pair.count > 1 {
                                    DMHairline().padding(.leading, 64)
                                }
                            }
                        }
                        .frame(width: 320)
                    }
                }
                .padding(.horizontal, DMSpacing.gutter)
            }
        }
    }

    private func compactLockupRow(_ entry: GameLibraryEntry) -> some View {
        let store = StorefrontKind(storeSource: entry.storeSource)?.cardLabel ?? "Local"
        let meta = LauncherStyle.playtimeText(entry.totalPlaySeconds) ?? "Ready to play"
        return HStack(spacing: 12) {
            GameArtworkView(entry: entry, style: .icon, size: 50)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(DMColor.ink)
                    .lineLimit(1)
                Text("\(store) · \(meta)")
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Play") { vm.play(entry) }
                .buttonStyle(DMSecondaryButtonStyle())
                .disabled(vm.isRunning || vm.runtimePaths == nil)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture { onOpenGame(entry) }
    }

    private func shelfHeader(_ title: String, sticker: TrazoSticker, actionTitle: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            TrazoStickerView(sticker: sticker, size: 24, interactive: true)
            Button(action: action) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(DMFont.sectionTitle)
                        .foregroundStyle(DMColor.ink)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(DMColor.inkFaint)
                }
            }
            .buttonStyle(.plain)
            Spacer()
            Button(actionTitle, action: action)
                .buttonStyle(.borderless)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundStyle(DMColor.accent)
        }
        .padding(.horizontal, DMSpacing.gutter)
    }
}

// MARK: - Apple Games 16:9 Wide Card (shared by Home & Library)

struct AppleGamesWideCard: View {
    @ObservedObject var vm: DirectMetalViewModel
    let entry: GameLibraryEntry
    var width: CGFloat? = nil
    let onOpen: (GameLibraryEntry) -> Void

    @State private var hovering = false
    @State private var pressing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isRunning: Bool { vm.runningGameID == entry.id }
    private var playDisabled: Bool { vm.isRunning || vm.runtimePaths == nil }

    private var subtitle: String {
        var parts: [String] = []
        if let store = StorefrontKind(storeSource: entry.storeSource)?.cardLabel {
            parts.append(store)
        }
        if let pt = LauncherStyle.playtimeText(entry.totalPlaySeconds) {
            parts.append(pt)
        } else {
            parts.append("Ready to play")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DMRadius.container, style: .continuous)
        let lifted = hovering && !reduceMotion

        Color.clear
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(width: width)
            .overlay {
                ZStack(alignment: .bottomLeading) {
                    CinematicGameBackdrop(entry: entry, isHero: false)
                        .scaleEffect(lifted ? 1.03 : 1.0)
                        .animation(reduceMotion ? nil : DMMotion.snappy, value: lifted)

                    // Top-leading favorite toggle + top-trailing live running badge
                    VStack {
                        HStack {
                            if hovering || entry.isFavorite {
                                Button { vm.toggleFavorite(entry) } label: {
                                    Image(systemName: entry.isFavorite ? "star.fill" : "star")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(entry.isFavorite ? DMPastel.butter.ink : DMColor.ink)
                                        .symbolEffect(.bounce, value: entry.isFavorite)
                                        .frame(width: 28, height: 28)
                                        .background(.ultraThinMaterial, in: Circle())
                                        .overlay(Circle().strokeBorder(DMColor.specularTop.opacity(0.45), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                            if isRunning {
                                HStack(spacing: 5) {
                                    DMStatusDot(tone: .success, size: 6, pulsing: true)
                                    Text("Playing").font(DMFont.pill).foregroundStyle(DMColor.ink)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                            }
                        }
                        Spacer()
                    }
                    .padding(11)

                    // Bottom Apple Games lockup: real squircle game icon + title/subtitle + hover Play pill
                    HStack(spacing: 10) {
                        GameArtworkView(entry: entry, style: .icon, size: 38)
                            .shadow(color: .black.opacity(0.20), radius: 6, y: 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title)
                                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                .foregroundStyle(DMColor.ink)
                                .lineLimit(1)
                            Text(subtitle)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(DMColor.inkMuted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button {
                            vm.play(entry)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "play.fill").font(.system(size: 9, weight: .bold))
                                Text("Play").font(.system(size: 11.5, weight: .bold, design: .rounded))
                            }
                            .foregroundStyle(hovering ? DMColor.ctaInk : DMColor.ink)
                            .padding(.horizontal, 11)
                            .frame(height: 26)
                            .background {
                                if hovering {
                                    Capsule(style: .continuous).fill(DMColor.ctaFill)
                                } else {
                                    Capsule(style: .continuous).fill(.ultraThinMaterial)
                                }
                            }
                            .overlay(DMSpecularCapsuleRim(emphasized: hovering))
                        }
                        .buttonStyle(.plain)
                        .disabled(playDisabled)
                    }
                    .padding(11)
                }
            }
            .clipShape(shape)
            .overlay(DMSpecularRim(cornerRadius: DMRadius.container, emphasized: hovering))
            .shadow(color: .black.opacity(hovering ? 0.16 : 0.06), radius: hovering ? 16 : 6, y: hovering ? 7 : 3)
            .scaleEffect(pressing && !reduceMotion ? 0.985 : (lifted ? 1.015 : 1.0))
            .offset(y: lifted ? -2 : 0)
            .animation(reduceMotion ? nil : DMMotion.snappy, value: hovering)
            .animation(reduceMotion ? nil : DMMotion.snappy, value: pressing)
            .contentShape(shape)
            .onHover { hovering = $0 }
            .onTapGesture { onOpen(entry) }
            .onLongPressGesture(minimumDuration: 0, maximumDistance: 12, pressing: { pressing = $0 }, perform: {})
            .contextMenu {
                Button("Play") { vm.play(entry) }.disabled(playDisabled)
                Button("Open Game Page") { onOpen(entry) }
                Button(entry.isFavorite ? "Remove from Favorites" : "Add to Favorites") { vm.toggleFavorite(entry) }
                Divider()
                Button("Show in Finder") { vm.revealInFinder(entry) }
                Button("Remove from Library…", role: .destructive) {
                    vm.selectedID = entry.id
                    vm.showRemoveConfirm = true
                }
            }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

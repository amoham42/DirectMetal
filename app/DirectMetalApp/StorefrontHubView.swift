import AppKit
import SwiftUI

// Apple Games "Stores" tab: pastel Astryx cards with bundled Trazo wax-crayon stickers for Steam,
// Epic Games, GOG Galaxy, Battle.net and Ubisoft Connect.

// MARK: - Presentation helpers

extension StorefrontKind {
    var hubTagline: String {
        switch self {
        case .steam: return "Your Steam library, playable natively on Mac."
        case .epic: return "Epic Games Store, including your free games."
        case .gog: return "DRM-free classics with cloud saves."
        case .battlenet: return "Blizzard favorites like Diablo and Overwatch."
        case .ubisoft: return "Assassin’s Creed, Far Cry and more."
        }
    }

    var cardLabel: String {
        self == .gog ? "GOG" : displayName
    }

    init?(storeSource: String?) {
        guard let raw = storeSource?.lowercased(), let kind = StorefrontKind(rawValue: raw) else { return nil }
        self = kind
    }
}

extension StorefrontStatus {
    var badgeText: String {
        guard isConnected else { return "Not connected" }
        let games = "\(gameCount) game\(gameCount == 1 ? "" : "s")"
        switch installSource {
        case .notConnected, .directMetalPrefix:
            return "Connected · \(games)"
        case .heroicLinked:
            return gameCount > 0 ? "Synced via Heroic · \(games)" : "Synced via Heroic"
        case .externalPrefix:
            return installSource.label
        }
    }

    var badgeTone: DMTone {
        isConnected ? .success : .neutral
    }
}

extension DirectMetalViewModel {
    func isStorefrontConnected(_ kind: StorefrontKind) -> Bool {
        storefrontStatuses[kind]?.isConnected == true || storeGameCount(kind) > 0
    }

    var connectedPrimaryStoreCount: Int {
        StorefrontKind.allCases.filter { $0.isPrimary && isStorefrontConnected($0) }.count
    }

    var connectedStoreCount: Int {
        StorefrontKind.allCases.filter { isStorefrontConnected($0) }.count
    }
}

/// Pastel tile featuring the storefront's Trazo hand-drawn sticker.
struct StorefrontIcon: View {
    let kind: StorefrontKind
    var size: CGFloat = 44

    var body: some View {
        TrazoStickerBadge(sticker: kind.trazoSticker, pastel: kind.pastel, size: size)
    }
}

// MARK: - Hub

struct StorefrontHubView: View {
    @ObservedObject var vm: DirectMetalViewModel
    var onSelectStoreGames: ((StorefrontKind) -> Void)? = nil

    private static let primaryColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 270, maximum: 420), spacing: DMSpacing.lg, alignment: .top),
    ]

    private var primaryKinds: [StorefrontKind] { StorefrontKind.allCases.filter(\.isPrimary) }
    private var moreKinds: [StorefrontKind] { StorefrontKind.allCases.filter { !$0.isPrimary } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if vm.runtimePaths == nil {
                    RuntimeSetupCard(vm: vm)
                }
                header
                if let error = vm.storefrontTaskError {
                    errorBanner(error)
                }
                LazyVGrid(columns: Self.primaryColumns, alignment: .leading, spacing: DMSpacing.lg) {
                    ForEach(primaryKinds) { kind in
                        StorefrontCard(vm: vm, kind: kind, compact: false, onViewGames: onSelectStoreGames)
                    }
                }
                DMSection("More Storefronts", sticker: .littleGreenAlien) {
                    LazyVGrid(columns: Self.primaryColumns, alignment: .leading, spacing: DMSpacing.lg) {
                        ForEach(moreKinds) { kind in
                            StorefrontCard(vm: vm, kind: kind, compact: true, onViewGames: onSelectStoreGames)
                        }
                    }
                }
                footer
            }
            .padding(.horizontal, DMSpacing.gutter)
            .padding(.top, DMLayout.topChromeHeight + 20)
            .padding(.bottom, 76)
            .frame(maxWidth: DMLayout.contentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .ignoresSafeArea(.container, edges: .top)
        .onAppear { vm.refreshStorefronts() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 18) {
            TrazoStickerBadge(sticker: .gameRewardChest, pastel: .lavender, size: 64)
            VStack(alignment: .leading, spacing: 6) {
                Text(vm.connectedStoreCount > 0
                     ? "\(vm.connectedStoreCount) STORE\(vm.connectedStoreCount == 1 ? "" : "S") CONNECTED"
                     : "PC GAME STORES ON MAC")
                    .font(DMFont.eyebrow)
                    .tracking(1.0)
                    .foregroundStyle(DMPastel.blush.ink)
                Text("Connect Your Game Stores")
                    .font(DMFont.pageTitle)
                    .foregroundStyle(DMColor.ink)
                Text("Sign in once. Games you install appear in Home and Library automatically — no manual setup.")
                    .font(.system(size: 14, design: .rounded))
                    .foregroundStyle(DMColor.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: DMRadius.container, style: .continuous)
        return HStack(alignment: .center, spacing: DMSpacing.md) {
            TrazoStickerView(sticker: .exclamationMark, size: 24)
            Text(message)
                .font(DMFont.rowLabel)
                .foregroundStyle(DMColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: DMSpacing.sm)
            Button { vm.storefrontTaskError = nil } label: {
                Image(systemName: "xmark").font(.system(size: 10.5, weight: .semibold)).frame(width: 20, height: 20)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(DMColor.inkMuted)
        }
        .padding(.horizontal, DMSpacing.lg)
        .padding(.vertical, DMSpacing.md)
        .background(DMPastel.butter.fill, in: shape)
        .overlay(shape.strokeBorder(DMPastel.butter.border, lineWidth: 1))
    }

    private var footer: some View {
        VStack(spacing: 0) {
            DMHairline()
            HStack(spacing: DMSpacing.sm) {
                TrazoStickerView(sticker: .gameCoin, size: 18)
                Text("Have a standalone DRM-free Windows game?")
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkMuted)
                Button("Add Local Game…") { vm.openAddPanel() }
                    .buttonStyle(.borderless)
                    .font(DMFont.rowCaption.weight(.semibold))
                    .foregroundStyle(DMColor.accent)
                Spacer(minLength: 0)
            }
            .padding(.top, DMSpacing.md)
        }
    }
}

// MARK: - Pastel Store Card

struct StorefrontCard: View {
    @ObservedObject var vm: DirectMetalViewModel
    let kind: StorefrontKind
    var compact = false
    var onViewGames: ((StorefrontKind) -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var status: StorefrontStatus? { vm.storefrontStatuses[kind] }
    private var isConnected: Bool { vm.isStorefrontConnected(kind) }
    private var isWorking: Bool { vm.activeStorefrontTask == kind }
    private var otherTaskRunning: Bool { vm.activeStorefrontTask != nil && !isWorking }

    var body: some View {
        DMCard(padding: compact ? 16 : 20, radius: DMRadius.container, tint: isConnected ? kind.pastel : nil) {
            VStack(alignment: .leading, spacing: compact ? 12 : 14) {
                HStack(alignment: .center, spacing: 12) {
                    StorefrontIcon(kind: kind, size: compact ? 40 : 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(kind.displayName)
                            .font(.system(size: compact ? 15 : 17, weight: .bold, design: .rounded))
                            .foregroundStyle(DMColor.ink)
                            .lineLimit(1)
                        connectionBadge
                    }
                    Spacer(minLength: 0)
                    if isConnected && !isWorking {
                        Button { vm.scanLibrary() } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .semibold))
                                .symbolEffect(.rotate, isActive: vm.isScanning && !reduceMotion)
                                .frame(width: 26, height: 26)
                                .background(DMColor.surface, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(DMColor.inkMuted)
                        .disabled(vm.isScanning)
                        .help("Sync newly installed \(kind.displayName) games")
                    }
                }
                Text(kind.hubTagline)
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(DMColor.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: compact ? nil : 34, alignment: .topLeading)
                Spacer(minLength: 0)
                if isWorking {
                    progress
                } else {
                    actions
                }
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
        .dmHoverLift(cornerRadius: DMRadius.container)
    }

    @ViewBuilder
    private var connectionBadge: some View {
        if isWorking {
            DMPill(text: "Setting up…", tone: .accent)
        } else if let status {
            HStack(spacing: 5) {
                DMStatusDot(tone: status.badgeTone)
                Text(isConnected && !status.isConnected ? "Connected · \(vm.storeGameCount(kind)) games" : status.badgeText)
                    .font(DMFont.rowCaption.weight(.medium))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(isConnected ? DMColor.ink : DMColor.inkMuted)
                    .lineLimit(1)
            }
        } else {
            Text("Checking…").font(DMFont.rowCaption).foregroundStyle(DMColor.inkFaint)
        }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 6) {
            if vm.storefrontTaskFraction >= 0 {
                ProgressView(value: min(max(vm.storefrontTaskFraction, 0), 1))
                    .progressViewStyle(.linear)
                    .tint(kind.pastel.ink)
            } else {
                ProgressView().progressViewStyle(.linear).tint(kind.pastel.ink)
            }
            Text(vm.storefrontTaskPhase.isEmpty ? "Working…" : vm.storefrontTaskPhase)
                .font(DMFont.rowCaption)
                .foregroundStyle(DMColor.inkMuted)
                .lineLimit(2)
        }
    }

    @ViewBuilder
    private var actions: some View {
        if isConnected {
            HStack(spacing: DMSpacing.sm) {
                if status?.canOpenClient == true {
                    Button("Open \(kind.shortName)") { vm.openStorefront(kind) }
                        .buttonStyle(DMPrimaryButtonStyle())
                        .disabled(otherTaskRunning || vm.runtimePaths == nil)
                }
                Button("Games") {
                    if let onViewGames { onViewGames(kind) } else { vm.selectStorefrontFilter(kind) }
                }
                .buttonStyle(DMSecondaryButtonStyle())
                Spacer(minLength: 0)
            }
        } else {
            HStack(spacing: DMSpacing.sm) {
                Button("Connect \(kind.shortName)") { vm.connectStorefront(kind) }
                    .buttonStyle(DMPrimaryButtonStyle())
                    .disabled(otherTaskRunning || vm.runtimePaths == nil)
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - Quick-Connect Strip (Library)

struct StorefrontQuickConnectStrip: View {
    @ObservedObject var vm: DirectMetalViewModel
    let onDismiss: () -> Void

    private var unconnectedPrimary: [StorefrontKind] {
        StorefrontKind.allCases.filter { $0.isPrimary && !vm.isStorefrontConnected($0) }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DMRadius.container, style: .continuous)
        HStack(alignment: .center, spacing: 14) {
            TrazoStickerBadge(sticker: .gameRewardChest, pastel: .peach, size: 40)
            VStack(alignment: .leading, spacing: 7) {
                Text("Connect Steam, Epic Games, or GOG to play your PC library directly")
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .foregroundStyle(DMColor.ink)
                HStack(spacing: 8) {
                    ForEach(unconnectedPrimary) { kind in
                        Button { vm.connectStorefront(kind) } label: {
                            HStack(spacing: 5) {
                                TrazoStickerView(sticker: kind.trazoSticker, size: 15)
                                Text("Connect \(kind.shortName)")
                            }
                        }
                        .buttonStyle(DMSecondaryButtonStyle())
                        .disabled(vm.activeStorefrontTask != nil || vm.runtimePaths == nil)
                    }
                    Button("All Stores…") { vm.openStorefrontsHub() }
                        .buttonStyle(.borderless)
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(DMColor.accent)
                }
            }
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(DMColor.inkMuted)
            .help("Hide this banner")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial, in: shape)
        .background(DMPastel.peach.fill.opacity(0.45), in: shape)
        .overlay(DMSpecularRim(cornerRadius: DMRadius.container))
    }
}

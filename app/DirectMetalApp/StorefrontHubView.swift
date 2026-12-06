import AppKit
import SwiftUI

// Consumer-first storefront connection hub: sign in to Steam, Epic Games, GOG Galaxy, Battle.net or
// Ubisoft Connect once and installed games flow into the library. Backed by StorefrontConnectionManager.swift
// and the storefront methods on DirectMetalViewModel; styled by DirectMetalTheme.swift.

// MARK: - Presentation helpers

extension StorefrontKind {
    /// Short, human line for hub cards (the longer `tagline` is used as the hover help).
    var hubTagline: String {
        switch self {
        case .steam: return "Your Steam library, playable on Mac."
        case .epic: return "Epic Games Store, including your free games."
        case .gog: return "DRM-free classics with cloud saves."
        case .battlenet: return "Blizzard games like Diablo and Overwatch."
        case .ubisoft: return "Assassin’s Creed, Far Cry and more."
        }
    }

    /// Label used under poster cards (keeps GOG short; the client is called GOG Galaxy).
    var cardLabel: String {
        self == .gog ? "GOG" : displayName
    }

    /// Resolves a library entry's `storeSource` key.
    init?(storeSource: String?) {
        guard let raw = storeSource?.lowercased(), let kind = StorefrontKind(rawValue: raw) else { return nil }
        self = kind
    }
}

extension StorefrontStatus {
    /// Live badge text: `Not connected` / `Connected · N games` / `Synced via Heroic` / `Detected in Whisky`.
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

/// Store glyph on a quiet graphite tile.
struct StorefrontIcon: View {
    let kind: StorefrontKind
    var size: CGFloat = 40

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        Image(systemName: kind.symbolName)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(DMColor.ink)
            .frame(width: size, height: size)
            .background(DMColor.surfaceRaised, in: shape)
            .overlay(shape.strokeBorder(DMColor.hairline, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

// MARK: - Hub

struct StorefrontHubView: View {
    @ObservedObject var vm: DirectMetalViewModel

    private static let primaryColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 250, maximum: 420), spacing: DMSpacing.lg, alignment: .top),
    ]

    private var primaryKinds: [StorefrontKind] { StorefrontKind.allCases.filter(\.isPrimary) }
    private var moreKinds: [StorefrontKind] { StorefrontKind.allCases.filter { !$0.isPrimary } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DMSpacing.xl) {
                if vm.runtimePaths == nil {
                    RuntimeSetupCard(vm: vm)
                }
                header
                if let error = vm.storefrontTaskError {
                    errorBanner(error)
                }
                LazyVGrid(columns: Self.primaryColumns, alignment: .leading, spacing: DMSpacing.lg) {
                    ForEach(primaryKinds) { kind in
                        StorefrontCard(vm: vm, kind: kind, compact: false)
                    }
                }
                DMSection("More Storefronts") {
                    LazyVGrid(columns: Self.primaryColumns, alignment: .leading, spacing: DMSpacing.lg) {
                        ForEach(moreKinds) { kind in
                            StorefrontCard(vm: vm, kind: kind, compact: true)
                        }
                    }
                }
                footer
            }
            .padding(DMSpacing.xxl)
            .frame(maxWidth: DMLayout.contentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .navigationTitle("Stores")
        .onAppear { vm.refreshStorefronts() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: DMSpacing.sm) {
            Text(vm.connectedStoreCount > 0
                 ? "\(vm.connectedStoreCount) STORE\(vm.connectedStoreCount == 1 ? "" : "S") CONNECTED"
                 : "WINDOWS GAMES ON APPLE SILICON")
                .contentTransition(.numericText(value: Double(vm.connectedStoreCount)))
                .animation(DMMotion.snappy, value: vm.connectedStoreCount)
                .font(DMFont.eyebrow)
                .tracking(0.9)
                .foregroundStyle(DMColor.inkMuted)
            Text("Connect Your Game Stores")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(DMColor.ink)
            Text("Sign in to your PC game stores once. Games you install appear in your library ready to play — no manual setup.")
                .font(.system(size: 14))
                .foregroundStyle(DMColor.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 560, alignment: .leading)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DMSpacing.sm) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(DMColor.warning)
            Text(message)
                .font(DMFont.rowLabel)
                .foregroundStyle(DMColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: DMSpacing.sm)
            Button {
                vm.storefrontTaskError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(DMColor.inkMuted)
            .help("Dismiss")
            .accessibilityLabel("Dismiss error")
        }
        .padding(.horizontal, DMSpacing.md + 2)
        .padding(.vertical, DMSpacing.md - 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DMTone.warning.fill, in: RoundedRectangle(cornerRadius: DMRadius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DMRadius.md, style: .continuous).strokeBorder(DMTone.warning.stroke, lineWidth: 1))
    }

    private var footer: some View {
        VStack(spacing: 0) {
            DMHairline()
            HStack(spacing: DMSpacing.sm) {
                Text("Have a standalone DRM-free Windows game?")
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkMuted)
                Button("Add Local Game…") { vm.openAddPanel() }
                    .buttonStyle(.borderless)
                    .font(DMFont.rowCaption.weight(.medium))
                    .foregroundStyle(DMColor.accent)
                    .help("Add a Windows .exe or a game folder (⌘O)")
                Spacer(minLength: 0)
            }
            .padding(.top, DMSpacing.md)
        }
        .padding(.top, DMSpacing.sm)
    }
}

// MARK: - Store card

struct StorefrontCard: View {
    @ObservedObject var vm: DirectMetalViewModel
    let kind: StorefrontKind
    /// Secondary storefronts use a denser card.
    var compact = false

    private var status: StorefrontStatus? { vm.storefrontStatuses[kind] }
    private var isConnected: Bool { vm.isStorefrontConnected(kind) }
    private var isWorking: Bool { vm.activeStorefrontTask == kind }
    private var otherTaskRunning: Bool { vm.activeStorefrontTask != nil && !isWorking }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        DMCard(padding: compact ? DMSpacing.md + 2 : DMSpacing.lg + 2, radius: DMRadius.lg) {
            VStack(alignment: .leading, spacing: compact ? DMSpacing.sm + 2 : DMSpacing.md + 2) {
                HStack(alignment: .center, spacing: DMSpacing.md) {
                    StorefrontIcon(kind: kind, size: compact ? 34 : 42)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(kind.displayName)
                            .font(.system(size: compact ? 14 : 16, weight: .semibold))
                            .foregroundStyle(DMColor.ink)
                            .lineLimit(1)
                        connectionBadge
                    }
                    Spacer(minLength: 0)
                    if isConnected && !isWorking {
                        Button {
                            vm.scanLibrary()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .medium))
                                .symbolEffect(.rotate, options: .repeating, isActive: vm.isScanning && !reduceMotion)
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(DMColor.inkMuted)
                        .disabled(vm.isScanning)
                        .help("Sync newly installed \(kind.displayName) games")
                        .accessibilityLabel("Sync \(kind.displayName) games")
                    }
                }
                Text(kind.hubTagline)
                    .font(.system(size: 12.5))
                    .foregroundStyle(DMColor.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: compact ? nil : 34, alignment: .topLeading)
                    .help(kind.tagline)
                Spacer(minLength: 0)
                if isWorking {
                    progress
                } else {
                    actions
                }
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
        .dmHoverLift(cornerRadius: DMRadius.lg)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(kind.displayName), \(status?.badgeText ?? "checking")")
    }

    @ViewBuilder
    private var connectionBadge: some View {
        if isWorking {
            HStack(spacing: 5) {
                DMLiveDot(size: 6, tone: .accent)
                Text(status?.canOpenClient == true ? "Open" : "Setting up…")
                    .font(DMFont.rowCaption.weight(.medium))
                    .foregroundStyle(DMColor.accent)
            }
        } else if let status {
            HStack(spacing: 5) {
                DMStatusDot(tone: status.badgeTone)
                Text(isConnected && !status.isConnected ? "Connected · \(vm.storeGameCount(kind)) games" : status.badgeText)
                    .font(DMFont.rowCaption.weight(.medium))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(vm.storeGameCount(kind))))
                    .animation(reduceMotion ? nil : DMMotion.snappy, value: vm.storeGameCount(kind))
                    .foregroundStyle(isConnected ? DMColor.ink : DMColor.inkMuted)
                    .lineLimit(1)
            }
        } else {
            Text("Checking…")
                .font(DMFont.rowCaption)
                .foregroundStyle(DMColor.inkFaint)
        }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: DMSpacing.xs + 2) {
            if vm.storefrontTaskFraction >= 0 {
                ProgressView(value: min(max(vm.storefrontTaskFraction, 0), 1))
                    .progressViewStyle(.linear)
                    .tint(DMColor.accent)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(DMColor.accent)
            }
            Text(vm.storefrontTaskPhase.isEmpty ? "Working…" : vm.storefrontTaskPhase)
                .font(DMFont.rowCaption)
                .foregroundStyle(DMColor.inkMuted)
                .lineLimit(2)
        }
        .frame(minHeight: 26)
    }

    @ViewBuilder
    private var actions: some View {
        if isConnected {
            HStack(spacing: DMSpacing.sm) {
                if status?.canOpenClient == true {
                    Button("Open \(kind.shortName)") { vm.openStorefront(kind) }
                        .buttonStyle(DMPrimaryButtonStyle())
                        .disabled(otherTaskRunning || vm.runtimePaths == nil)
                        .help("Open \(kind.displayName) to sign in, buy or install games")
                }
                Button("Games") { vm.selectStorefrontFilter(kind) }
                    .buttonStyle(DMSecondaryButtonStyle())
                    .help("Show your \(kind.displayName) games in the library")
                Spacer(minLength: 0)
            }
        } else {
            HStack(spacing: DMSpacing.sm) {
                Button("Connect \(kind.shortName)") { vm.connectStorefront(kind) }
                    .buttonStyle(DMPrimaryButtonStyle())
                    .disabled(otherTaskRunning || vm.runtimePaths == nil)
                    .help(vm.runtimePaths == nil
                          ? "Install the DirectMetal runtime first"
                          : "Download and set up \(kind.displayName), then sign in")
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - Quick-connect strip (library shelf)

/// Compact banner shown above the library until the user connects at least two primary stores.
struct StorefrontQuickConnectStrip: View {
    @ObservedObject var vm: DirectMetalViewModel
    let onDismiss: () -> Void

    private var unconnected: [StorefrontKind] {
        StorefrontKind.allCases.filter { $0.isPrimary && !vm.isStorefrontConnected($0) }
    }

    var body: some View {
        DMCard(padding: DMSpacing.md + 2, radius: DMRadius.lg, glass: true) {
            HStack(alignment: .center, spacing: DMSpacing.md) {
                Image(systemName: "link")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DMColor.accent)
                    .frame(width: 30, height: 30)
                    .background(DMColor.accentSurface, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: DMSpacing.sm) {
                    Text("Connect Steam, Epic Games, or GOG to play your PC library directly")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DMColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let task = vm.activeStorefrontTask {
                        HStack(spacing: DMSpacing.sm) {
                            ProgressView().controlSize(.mini)
                            Text(vm.storefrontTaskPhase.isEmpty ? "Setting up \(task.displayName)…" : vm.storefrontTaskPhase)
                                .font(DMFont.rowCaption)
                                .foregroundStyle(DMColor.inkMuted)
                                .lineLimit(1)
                        }
                    } else {
                        pills
                    }
                }
                Spacer(minLength: 0)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(DMColor.inkFaint)
                .help("Hide this suggestion (stores stay available in the sidebar)")
                .accessibilityLabel("Hide store suggestion")
            }
        }
    }

    private var pills: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DMSpacing.sm) { pillButtons }
            VStack(alignment: .leading, spacing: DMSpacing.xs + 2) { pillButtons }
        }
    }

    @ViewBuilder
    private var pillButtons: some View {
        ForEach(unconnected) { kind in
            Button {
                vm.connectStorefront(kind)
            } label: {
                Label("Connect \(kind.shortName)", systemImage: kind.symbolName)
            }
            .buttonStyle(DMSecondaryButtonStyle())
            .disabled(vm.runtimePaths == nil)
            .help(vm.runtimePaths == nil ? "Install the DirectMetal runtime first" : kind.tagline)
        }
        Button("All Stores…") { vm.openStorefrontsHub() }
            .buttonStyle(.borderless)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(DMColor.accent)
    }
}

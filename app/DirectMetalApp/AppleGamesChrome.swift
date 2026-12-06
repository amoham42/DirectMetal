import AppKit
import SwiftUI

// Apple Games (macOS Tahoe) floating Liquid Glass chrome:
// - Centered floating pill tab bar (Home · Library · Stores) hovering over full-bleed content
// - Contextual top-left circular Back glass button when viewing a Game Page
// - Top-right expandable Search glass pill + Tools menu circle
// - Bottom-center floating Toast / Now Playing / Controller HUD (replaces legacy status bar)

enum AppleGamesTab: String, CaseIterable, Identifiable {
    case home = "Home"
    case library = "Library"
    case stores = "Stores"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .home: return "house.fill"
        case .library: return "square.grid.2x2.fill"
        case .stores: return "bag.fill"
        }
    }
}

/// Floating top chrome overlay matching Apple's shipping macOS Tahoe Games.app.
struct AppleGamesTopChrome: View {
    @ObservedObject var vm: DirectMetalViewModel
    @Binding var selectedTab: AppleGamesTab
    let isShowingGameDetail: Bool
    let onBack: () -> Void

    @Namespace private var tabNamespace
    @State private var searchExpanded = false
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // Centered floating Liquid Glass pill tab bar
            floatingTabPill

            // Leading Back circle + Trailing Search & Tools circles
            HStack(spacing: DMSpacing.sm) {
                if isShowingGameDetail {
                    glassCircleButton(systemImage: "chevron.left", help: "Back (Esc / ⌘[)") {
                        onBack()
                    }
                    .padding(.leading, 76) // Clear macOS traffic lights
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
                }
                Spacer(minLength: DMSpacing.md)
                expandableSearchPill
                if vm.isScanning {
                    syncSpinnerPill
                        .transition(.opacity)
                }
                toolsGlassMenu
            }
            .padding(.horizontal, 18)
        }
        .frame(height: DMLayout.topChromeHeight)
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : DMMotion.snappy, value: isShowingGameDetail)
        .animation(reduceMotion ? nil : DMMotion.snappy, value: searchExpanded)
        .onChange(of: vm.searchFocusRequest) {
            guard vm.searchFocusPending else { return }
            vm.searchFocusPending = false
            searchExpanded = true
            searchFocused = true
        }
    }

    // MARK: Floating Liquid Glass Pill Tab Bar

    private var floatingTabPill: some View {
        HStack(spacing: 3) {
            ForEach(AppleGamesTab.allCases) { tab in
                let isActive = !isShowingGameDetail && selectedTab == tab
                Button {
                    withAnimation(reduceMotion ? nil : DMMotion.snappy) {
                        selectedTab = tab
                        switch tab {
                        case .home:
                            vm.showStorefrontsView = false
                            vm.showGalleryView = true
                        case .library:
                            vm.showStorefrontsView = false
                            vm.showGalleryView = true
                        case .stores:
                            vm.openStorefrontsHub()
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.symbolName)
                            .font(.system(size: 12, weight: .semibold))
                        Text(tab.rawValue)
                            .font(.system(size: 13, weight: isActive ? .bold : .medium, design: .rounded))
                    }
                    .foregroundStyle(isActive ? DMColor.ink : DMColor.inkMuted)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background {
                        if isActive {
                            Capsule(style: .continuous)
                                .fill(DMPastel.periwinkle.fill)
                                .overlay(Capsule(style: .continuous).strokeBorder(DMPastel.periwinkle.border, lineWidth: 1))
                                .matchedGeometryEffect(id: "appleGamesActiveTab", in: tabNamespace)
                        }
                    }
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.rawValue)
                .accessibilityAddTraits(isActive ? .isSelected : [])
            }
        }
        .padding(4)
        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
        .background(DMColor.surface.opacity(0.6), in: Capsule(style: .continuous))
        .overlay(DMSpecularCapsuleRim())
        .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
    }

    // MARK: Expandable Search Pill

    private var expandableSearchPill: some View {
        HStack(spacing: 6) {
            Button {
                if searchExpanded && vm.searchText.isEmpty {
                    searchExpanded = false
                    searchFocused = false
                } else {
                    searchExpanded = true
                    searchFocused = true
                }
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(searchExpanded ? DMColor.accent : DMColor.ink)
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Search your library (⌘F)")

            if searchExpanded {
                TextField("Search games…", text: $vm.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(DMColor.ink)
                    .focused($searchFocused)
                    .frame(width: 158)
                    .onChange(of: vm.searchText) {
                        if !vm.searchText.trimmingCharacters(in: .whitespaces).isEmpty && selectedTab != .library {
                            selectedTab = .library
                            vm.showStorefrontsView = false
                            vm.showGalleryView = true
                        }
                    }
                    .onExitCommand {
                        vm.searchText = ""
                        searchExpanded = false
                        searchFocused = false
                    }
                if !vm.searchText.isEmpty {
                    Button {
                        vm.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(DMColor.inkFaint)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
        }
        .padding(.horizontal, searchExpanded ? 10 : 4)
        .frame(height: 36)
        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
        .background(DMColor.surface.opacity(0.6), in: Capsule(style: .continuous))
        .overlay(DMSpecularCapsuleRim(emphasized: searchFocused))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    }

    private var syncSpinnerPill: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.trianglehead.2.clockwise")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(DMColor.accent)
                .symbolEffect(.rotate, isActive: !reduceMotion)
            Text("Syncing")
                .font(DMFont.pill)
                .foregroundStyle(DMColor.inkMuted)
        }
        .padding(.horizontal, 11)
        .frame(height: 36)
        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
        .overlay(DMSpecularCapsuleRim())
    }

    // MARK: Tools Circle Menu

    private var toolsGlassMenu: some View {
        let hasUpdate = vm.dualStatus?.anyUpdateAvailable == true
        return Menu {
            Button { vm.openCommandPalette() } label: { Label("Quick Launch… (⌘K)", systemImage: "command") }
            Button { vm.scanLibrary() } label: { Label("Sync Libraries (⌘R)", systemImage: "arrow.clockwise") }
            Divider()
            Button { vm.openControllers() } label: { Label("Controllers…", systemImage: "gamecontroller") }
            Button { vm.openCollectionsManager() } label: { Label("Collections…", systemImage: "folder") }
            Button { vm.openProfileBrowser() } label: {
                Label("Game Profiles (\(GameProfileRegistry.shared.profiles.count))…", systemImage: "sparkles")
            }
            Divider()
            Button { vm.openSystemHealth() } label: { Label("System Health & Cache…", systemImage: "stethoscope") }
            Button { vm.openPrefixManager() } label: { Label("Manage Prefixes…", systemImage: "externaldrive") }
            Button { vm.openUpdates() } label: {
                Label(hasUpdate ? "Update Available…" : "Check for Updates…", systemImage: "arrow.down.circle")
            }
            Divider()
            Button { vm.openAddPanel() } label: { Label("Add Local Windows .exe…", systemImage: "plus") }
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DMColor.ink)
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
                    .background(DMColor.surface.opacity(0.6), in: Circle())
                    .overlay(Circle().strokeBorder(LinearGradient(colors: [DMColor.specularTop, DMColor.specularBottom],
                                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1))
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                if hasUpdate {
                    Circle()
                        .fill(DMPastel.blush.ink)
                        .frame(width: 8, height: 8)
                        .offset(x: -5, y: 5)
                }
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Tools, Controllers, Health & Settings")
        .accessibilityLabel("Tools and Settings")
    }

    private func glassCircleButton(systemImage: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(DMColor.ink)
                .frame(width: 36, height: 36)
                .background(.ultraThinMaterial, in: Circle())
                .background(DMColor.surface.opacity(0.6), in: Circle())
                .overlay(Circle().strokeBorder(LinearGradient(colors: [DMColor.specularTop, DMColor.specularBottom],
                                                              startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Floating bottom-center Liquid Glass HUD (Toasts, Now Playing, or Controller status).
struct AppleGamesBottomHUD: View {
    @ObservedObject var vm: DirectMetalViewModel
    @ObservedObject var peripherals: PeripheralMonitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let toast = vm.toast {
                DMToastBanner(toast: toast) { vm.dismissToast(id: toast.id) }
                    .id(toast.id)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            } else if let runningID = vm.runningGameID,
                      let running = vm.library.first(where: { $0.id == runningID }) {
                HStack(spacing: 9) {
                    DMStatusDot(tone: .success, size: 7, pulsing: true)
                    GameArtworkView(entry: running, style: .icon, size: 20)
                    Text("Playing \(running.title)")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(DMColor.ink)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule(style: .continuous))
                .overlay(DMSpecularCapsuleRim())
                .shadow(color: .black.opacity(0.16), radius: 16, y: 6)
                .transition(.opacity)
            } else if let controller = peripherals.controllers.first {
                Button { vm.openControllers() } label: {
                    HStack(spacing: 8) {
                        TrazoStickerView(sticker: .mechanicalKeyboard, size: 18)
                        Text(controller.summary)
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(DMColor.ink)
                            .lineLimit(1)
                        Text("Configure")
                            .font(DMFont.pill)
                            .foregroundStyle(DMColor.accent)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                    .overlay(DMSpecularCapsuleRim())
                    .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }
        }
        .padding(.bottom, 16)
        .animation(reduceMotion ? nil : DMMotion.smooth, value: vm.toast?.id)
        .animation(reduceMotion ? nil : DMMotion.smooth, value: vm.runningGameID)
    }
}

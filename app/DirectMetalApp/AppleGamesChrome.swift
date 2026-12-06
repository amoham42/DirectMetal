import AppKit
import SwiftUI

// Minimal floating top glass chrome (one screen, no tab bar):
// - Leading: circular Back button only when viewing a Game Page
// - Trailing: Connect Stores pill, expandable Search circle, Tools circle
// - Bottom-center: floating Toast or Now Playing pill only when active

struct AppleGamesTopChrome: View {
    @ObservedObject var vm: DirectMetalViewModel
    let isShowingGameDetail: Bool
    let onBack: () -> Void
    let onOpenStores: () -> Void

    @State private var searchExpanded = false
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: DMSpacing.sm) {
            if isShowingGameDetail {
                glassCircleButton(systemImage: "chevron.left", help: "Back (Esc / ⌘[)") {
                    onBack()
                }
                .padding(.leading, 76)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
            }

            Spacer(minLength: DMSpacing.md)

            if vm.isScanning {
                Image(systemName: "arrow.trianglehead.2.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DMColor.accent)
                    .symbolEffect(.rotate, isActive: !reduceMotion)
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(DMColor.hairline, lineWidth: 1))
                    .help("Syncing library…")
                    .transition(.opacity)
            }

            expandableSearchPill
            storesPillButton
            toolsGlassMenu
        }
        .padding(.horizontal, 18)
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

    private var storesPillButton: some View {
        let connected = vm.connectedStoreCount > 0
        return Button(action: onOpenStores) {
            HStack(spacing: 6) {
                TrazoStickerView(sticker: .gameRewardChest, size: 16)
                Text("Stores")
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(DMColor.ink)
                if connected {
                    DMStatusDot(tone: .success, size: 6, pulsing: vm.activeStorefrontTask != nil)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(.ultraThinMaterial, in: Capsule(style: .continuous))
            .background(DMColor.surface.opacity(0.65), in: Capsule(style: .continuous))
            .overlay(DMSpecularCapsuleRim())
            .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .help("Connect Steam, Epic Games, GOG and more (⌘3)")
    }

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
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(searchExpanded ? DMColor.accent : DMColor.ink)
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Search (⌘F)")

            if searchExpanded {
                TextField("Search…", text: $vm.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(DMColor.ink)
                    .focused($searchFocused)
                    .frame(width: 150)
                    .onChange(of: vm.searchText) {
                        if !vm.searchText.trimmingCharacters(in: .whitespaces).isEmpty && isShowingGameDetail {
                            onBack()
                        }
                    }
                    .onExitCommand {
                        vm.searchText = ""
                        searchExpanded = false
                        searchFocused = false
                    }
                if !vm.searchText.isEmpty {
                    Button { vm.searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(DMColor.inkFaint)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, searchExpanded ? 10 : 4)
        .frame(height: 34)
        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
        .background(DMColor.surface.opacity(0.65), in: Capsule(style: .continuous))
        .overlay(DMSpecularCapsuleRim(emphasized: searchFocused))
        .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
    }

    private var toolsGlassMenu: some View {
        let hasUpdate = vm.dualStatus?.anyUpdateAvailable == true
        return Menu {
            Button { vm.openCommandPalette() } label: { Label("Quick Launch… (⌘K)", systemImage: "command") }
            Button { vm.scanLibrary() } label: { Label("Sync Libraries (⌘R)", systemImage: "arrow.clockwise") }
            Divider()
            Button { vm.openControllers() } label: { Label("Controllers…", systemImage: "gamecontroller") }
            Button { vm.openCollectionsManager() } label: { Label("Collections…", systemImage: "folder") }
            Button { vm.openProfileBrowser() } label: { Label("Game Profiles…", systemImage: "sparkles") }
            Divider()
            Button { vm.openSystemHealth() } label: { Label("System Health…", systemImage: "stethoscope") }
            Button { vm.openPrefixManager() } label: { Label("Prefixes…", systemImage: "externaldrive") }
            Button { vm.openUpdates() } label: {
                Label(hasUpdate ? "Update Available…" : "Check for Updates…", systemImage: "arrow.down.circle")
            }
            Divider()
            Button { vm.openAddPanel() } label: { Label("Add Local Game…", systemImage: "plus") }
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(DMColor.ink)
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial, in: Circle())
                    .background(DMColor.surface.opacity(0.65), in: Circle())
                    .overlay(Circle().strokeBorder(LinearGradient(colors: [DMColor.specularTop, DMColor.specularBottom],
                                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1))
                    .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
                if hasUpdate {
                    Circle().fill(DMPastel.blush.ink).frame(width: 8, height: 8).offset(x: -4, y: 4)
                }
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Tools & Settings")
    }

    private func glassCircleButton(systemImage: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DMColor.ink)
                .frame(width: 34, height: 34)
                .background(.ultraThinMaterial, in: Circle())
                .background(DMColor.surface.opacity(0.65), in: Circle())
                .overlay(Circle().strokeBorder(LinearGradient(colors: [DMColor.specularTop, DMColor.specularBottom],
                                                              startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Floating bottom-center HUD: only renders when a toast is shown or a game is actively running.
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
                    Text(running.title)
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(DMColor.ink)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule(style: .continuous))
                .overlay(DMSpecularCapsuleRim())
                .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
                .transition(.opacity)
            }
        }
        .padding(.bottom, 16)
        .animation(reduceMotion ? nil : DMMotion.smooth, value: vm.toast?.id)
        .animation(reduceMotion ? nil : DMMotion.smooth, value: vm.runningGameID)
    }
}

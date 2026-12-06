import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Root DirectMetal window modeled directly after Apple's macOS Tahoe Games.app:
// - Full-bleed pastel canvas (NO left sidebar split view, NO bottom status bar)
// - Floating centered Liquid Glass pill tab bar (Home · Library · Stores)
// - Contextual top-left circular Back glass button on Game Detail pages
// - Expandable top-right Search glass pill + Tools menu circle
// - Floating bottom-center Glass Toast / Now Playing / Controller HUD

struct DirectMetalContentView: View {
    @StateObject private var vm = DirectMetalViewModel()
    @StateObject private var peripherals = PeripheralMonitor()
    @State private var selectedTab: AppleGamesTab = .home
    @State private var isDropTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isShowingGameDetail: Bool {
        !vm.showStorefrontsView && !vm.showGalleryView && vm.selectedEntry != nil
    }

    private var activeScreenKey: String {
        if vm.showStorefrontsView { return "stores" }
        if isShowingGameDetail, let id = vm.selectedID { return "game-\(id)" }
        return "tab-\(selectedTab.rawValue)"
    }

    var body: some View {
        ZStack {
            // Dreamy pastel ambient canvas (adapts gracefully to Light & Dark macOS appearances)
            DMPastelCanvasBackdrop()

            // Main full-bleed page router
            pageContent
                .id(activeScreenKey)
                .transition(DMMotion.screenTransition(reduceMotion: reduceMotion))
                .animation(reduceMotion ? nil : DMMotion.smooth, value: activeScreenKey)
        }
        // Floating top Apple Games Liquid Glass chrome
        .overlay(alignment: .top) {
            AppleGamesTopChrome(
                vm: vm,
                selectedTab: $selectedTab,
                isShowingGameDetail: isShowingGameDetail,
                onBack: popBackFromGame
            )
        }
        // Floating bottom-center Glass Toast / Now Playing / Controller HUD
        .overlay(alignment: .bottom) {
            AppleGamesBottomHUD(vm: vm, peripherals: peripherals)
        }
        // Drag-and-drop overlay
        .overlay {
            if isDropTargeted {
                LauncherDropOverlay()
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : DMMotion.snappy, value: isDropTargeted)
        .frame(minWidth: 960, minHeight: 620)
        .focusedSceneObject(vm)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            vm.handleDrop(providers)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            vm.quietSyncLibrary()
        }
        .onChange(of: vm.showStorefrontsView) {
            if vm.showStorefrontsView {
                selectedTab = .stores
            } else if selectedTab == .stores {
                selectedTab = .library
            }
        }
        .sheet(isPresented: $vm.showImportSheet) { CacheImportSheet(vm: vm) }
        .sheet(isPresented: $vm.showUpdatesSheet) { UpdatesSheet(vm: vm) }
        .sheet(isPresented: $vm.showControllerSheet) { ControllerMappingSheet(entry: vm.selectedEntry) }
        .sheet(isPresented: $vm.showSystemHealthSheet) { SystemHealthSheet(vm: vm) }
        .sheet(isPresented: $vm.showPrefixManagerSheet) { PrefixManagerSheet(vm: vm) }
        .sheet(isPresented: $vm.showCommandPalette) { CommandPaletteSheet(vm: vm) }
        .sheet(isPresented: $vm.showLaunchHistorySheet) { LaunchHistorySheet(vm: vm) }
        .sheet(isPresented: $vm.showProfileBrowserSheet) { ProfileBrowserSheet(vm: vm) }
        .sheet(isPresented: $vm.showLaunchPlanSheet) {
            if let entry = vm.selectedEntry { LaunchPlanSheet(entry: entry, vm: vm) }
        }
        .sheet(isPresented: $vm.showHUDCustomizerSheet) { MetalHUDCustomizerSheet(vm: vm) }
        .sheet(isPresented: $vm.showLogTriageSheet) { LaunchLogTriageSheet() }
        .sheet(isPresented: $vm.showCustomProfileEditorSheet) {
            if let entry = vm.selectedEntry { CustomProfileEditorSheet(entry: entry, vm: vm) }
        }
        .sheet(isPresented: $vm.showLibraryReportSheet) { LibraryReportSheet(vm: vm) }
        .sheet(isPresented: $vm.showCollectionsSheet, onDismiss: { vm.reloadCollections() }) {
            CollectionsManagerSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showSaveBackupsSheet) { SaveBackupBrowserSheet(vm: vm) }
        .confirmationDialog(
            "Remove \(vm.selectedEntry?.title ?? "game") from the library?",
            isPresented: $vm.showRemoveConfirm,
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) { vm.removeSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The game files, prefix and shader cache stay on disk. Auto-scan will not re-add it.")
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        if vm.showStorefrontsView || selectedTab == .stores {
            StorefrontHubView(vm: vm) { storeKind in
                vm.showStorefrontsView = false
                vm.showGalleryView = true
                vm.activeStoreFilter = storeKind
                selectedTab = .library
            }
        } else if isShowingGameDetail, let entry = vm.selectedEntry {
            GameDetailView(vm: vm, peripherals: peripherals, entry: entry, onBack: popBackFromGame)
        } else if selectedTab == .home {
            HomeDashboardView(
                vm: vm,
                onOpenGame: openGamePage,
                onOpenLibrary: {
                    withAnimation(reduceMotion ? nil : DMMotion.snappy) {
                        vm.showStorefrontsView = false
                        vm.showGalleryView = true
                        selectedTab = .library
                    }
                },
                onOpenStores: {
                    withAnimation(reduceMotion ? nil : DMMotion.snappy) {
                        selectedTab = .stores
                        vm.openStorefrontsHub()
                    }
                }
            )
        } else {
            GamePosterGridView(vm: vm, onSelect: openGamePage)
        }
    }

    private func openGamePage(_ entry: GameLibraryEntry) {
        withAnimation(reduceMotion ? nil : DMMotion.smooth) {
            vm.selectedID = entry.id
            vm.showStorefrontsView = false
            vm.showGalleryView = false
        }
    }

    private func popBackFromGame() {
        withAnimation(reduceMotion ? nil : DMMotion.smooth) {
            vm.showStorefrontsView = false
            vm.showGalleryView = true
        }
    }
}

// MARK: - Drop target overlay

struct LauncherDropOverlay: View {
    var body: some View {
        ZStack {
            DMColor.canvas.opacity(0.76)
            RoundedRectangle(cornerRadius: DMRadius.page, style: .continuous)
                .strokeBorder(DMPastel.periwinkle.ink.opacity(0.75), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .padding(DMSpacing.lg)
            VStack(spacing: DMSpacing.md) {
                TrazoStickerBadge(sticker: .gameCoin, pastel: .periwinkle, size: 58)
                Text("Drop to add to your library")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(DMColor.ink)
                Text("Windows .exe files or game folders")
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkMuted)
            }
            .padding(.horizontal, DMSpacing.xxl + 8)
            .padding(.vertical, DMSpacing.xl)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DMRadius.container, style: .continuous))
            .overlay(DMSpecularRim(cornerRadius: DMRadius.container))
        }
        .allowsHitTesting(false)
    }
}

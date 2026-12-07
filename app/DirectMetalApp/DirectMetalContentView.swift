import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Single-screen DirectMetal window (no tabs, no sidebar, no bottom status bar):
// - Default screen: clean pastel Games grid
// - Clicking a game pushes its calm Game Page (< Back returns to Games)
// - Clicking "Stores" in the top-right opens the pastel Storefronts Sheet (Steam, Epic, GOG, etc.)

struct DirectMetalContentView: View {
    @StateObject private var vm = DirectMetalViewModel()
    @StateObject private var peripherals = PeripheralMonitor()
    @State private var isDropTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isShowingGameDetail: Bool {
        !vm.showGalleryView && vm.selectedEntry != nil
    }

    private var activeScreenKey: String {
        if isShowingGameDetail, let id = vm.selectedID { return "game-\(id)" }
        return "library"
    }

    var body: some View {
        ZStack(alignment: .top) {
            DMPastelCanvasBackdrop()

            Group {
                if isShowingGameDetail, let entry = vm.selectedEntry {
                    GameDetailView(vm: vm, peripherals: peripherals, entry: entry, onBack: popBackToLibrary)
                } else {
                    GamePosterGridView(vm: vm, onSelect: openGamePage)
                }
            }
            .id(activeScreenKey)
            .transition(DMMotion.screenTransition(reduceMotion: reduceMotion))
            .animation(reduceMotion ? nil : DMMotion.smooth, value: activeScreenKey)

            AppleGamesTopChrome(
                vm: vm,
                isShowingGameDetail: isShowingGameDetail,
                onBack: popBackToLibrary,
                onOpenStores: { vm.showStorefrontsView = true }
            )
            .zIndex(10)
        }
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .bottom) {
            AppleGamesBottomHUD(vm: vm, peripherals: peripherals)
        }
        .overlay {
            if isDropTargeted {
                LauncherDropOverlay().transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : DMMotion.snappy, value: isDropTargeted)
        .frame(minWidth: 920, minHeight: 600)
        .focusedSceneObject(vm)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            vm.handleDrop(providers)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            vm.quietSyncLibrary()
        }
        .sheet(isPresented: $vm.showStorefrontsView) {
            StoresModalSheet(vm: vm) { storeKind in
                vm.showStorefrontsView = false
                vm.showGalleryView = true
                vm.activeStoreFilter = storeKind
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
            Text("The game files, prefix and shader cache stay on disk.")
        }
    }

    private func openGamePage(_ entry: GameLibraryEntry) {
        withAnimation(reduceMotion ? nil : DMMotion.smooth) {
            vm.selectedID = entry.id
            vm.showGalleryView = false
        }
    }

    private func popBackToLibrary() {
        withAnimation(reduceMotion ? nil : DMMotion.smooth) {
            vm.showGalleryView = true
        }
    }
}

/// Clean pastel sheet opened by the top-right "Stores" pill so there's only one main screen.
private struct StoresModalSheet: View {
    @ObservedObject var vm: DirectMetalViewModel
    let onSelectStoreGames: (StorefrontKind) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            DMPastelCanvasBackdrop()
            StorefrontHubView(vm: vm, onSelectStoreGames: onSelectStoreGames)
                .padding(.top, -DMLayout.topChromeHeight + 12)
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(DMColor.inkMuted)
                    .frame(width: 28, height: 28)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(DMColor.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(16)
        }
        .frame(width: 820, height: 580)
    }
}

struct LauncherDropOverlay: View {
    var body: some View {
        ZStack {
            DMColor.canvas.opacity(0.76)
            RoundedRectangle(cornerRadius: DMRadius.page, style: .continuous)
                .strokeBorder(DMPastel.periwinkle.ink.opacity(0.75), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .padding(DMSpacing.lg)
            VStack(spacing: DMSpacing.md) {
                TrazoStickerBadge(sticker: .gameCoin, pastel: .periwinkle, size: 58)
                Text("Drop to add")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(DMColor.ink)
            }
            .padding(.horizontal, DMSpacing.xxl + 8)
            .padding(.vertical, DMSpacing.xl)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DMRadius.container, style: .continuous))
            .overlay(DMSpecularRim(cornerRadius: DMRadius.container))
        }
        .allowsHitTesting(false)
    }
}

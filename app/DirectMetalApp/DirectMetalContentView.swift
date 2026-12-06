import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Root launcher window: consumer sidebar + Library / Stores / Game Page detail, calm toolbar (Library | Stores,
// Quick Launch, one Tools menu), status bar, drop target and sheets.
// View model: DirectMetalGUI.swift · Design system: DirectMetalTheme.swift

// MARK: - Root view

struct DirectMetalContentView: View {
    @StateObject private var vm = DirectMetalViewModel()
    @StateObject private var peripherals = PeripheralMonitor()
    @State private var isDropTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Identity of the visible detail screen; changes drive the fluid screen transition.
    private var detailScreenKey: String {
        if vm.showStorefrontsView { return "stores" }
        if vm.showGalleryView { return "library" }
        if let id = vm.selectedEntry?.id { return "game:\(id)" }
        return "stores"
    }

    private var screenTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.985)), removal: .opacity)
    }

    var body: some View {
        VStack(spacing: 0) {
            NavigationSplitView {
                LibrarySidebar(vm: vm)
                    .navigationSplitViewColumnWidth(min: 250, ideal: 290, max: 400)
            } detail: {
                ZStack {
                    detailScreen
                        .id(detailScreenKey)
                        .transition(screenTransition)
                }
                .animation(reduceMotion ? .easeOut(duration: 0.12) : DMMotion.smooth, value: detailScreenKey)
                .overlay(alignment: .bottom) { DMToastHost(vm: vm) }
            }
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Picker("Section", selection: sectionBinding) {
                        Text("Library").tag(LauncherSection.library)
                        Text("Stores").tag(LauncherSection.stores)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help("Switch between your Library (⌘1) and Stores (⌘3)")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        vm.openCommandPalette()
                    } label: {
                        Label("Quick Launch", systemImage: "magnifyingglass")
                    }
                    .help("Quick Launch: find and play any game (⌘K)")
                }
                ToolbarItem(placement: .primaryAction) {
                    toolsMenu
                }
                if vm.updateChecking || vm.dualStatus?.anyUpdateAvailable == true {
                    ToolbarItem(placement: .primaryAction) {
                        UpdateToolbarButton(vm: vm)
                    }
                }
            }
            Divider()
            LauncherStatusBar(vm: vm)
        }
        .frame(minWidth: 920, minHeight: 600)
        .focusedSceneObject(vm)
        .overlay {
            if isDropTargeted {
                LauncherDropOverlay()
                    .transition(.opacity)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            vm.handleDrop(providers)
        }
        .sheet(isPresented: $vm.showImportSheet) {
            CacheImportSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showUpdatesSheet) {
            UpdatesSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showControllerSheet) {
            ControllerMappingSheet(entry: vm.selectedEntry)
        }
        .sheet(isPresented: $vm.showSystemHealthSheet) {
            SystemHealthSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showPrefixManagerSheet) {
            PrefixManagerSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showCommandPalette) {
            CommandPaletteSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showLaunchHistorySheet) {
            LaunchHistorySheet(vm: vm)
        }
        .sheet(isPresented: $vm.showProfileBrowserSheet) {
            ProfileBrowserSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showLaunchPlanSheet) {
            if let entry = vm.selectedEntry {
                LaunchPlanSheet(entry: entry, vm: vm)
            }
        }
        .sheet(isPresented: $vm.showHUDCustomizerSheet) {
            MetalHUDCustomizerSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showLogTriageSheet) {
            LaunchLogTriageSheet()
        }
        .sheet(isPresented: $vm.showCustomProfileEditorSheet) {
            if let entry = vm.selectedEntry {
                CustomProfileEditorSheet(entry: entry, vm: vm)
            }
        }
        .sheet(isPresented: $vm.showLibraryReportSheet) {
            LibraryReportSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showCollectionsSheet, onDismiss: { vm.reloadCollections() }) {
            CollectionsManagerSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showSaveBackupsSheet) {
            SaveBackupBrowserSheet(vm: vm)
        }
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

    // MARK: Detail screens

    @ViewBuilder
    private var detailScreen: some View {
        if vm.showStorefrontsView {
            StorefrontHubView(vm: vm)
        } else if vm.showGalleryView {
            GamePosterGridView(vm: vm) { picked in
                vm.selectedID = picked.id
                vm.showGalleryView = false
                vm.showStorefrontsView = false
            }
        } else if let entry = vm.selectedEntry {
            GameDetailView(vm: vm, peripherals: peripherals, entry: entry)
        } else {
            StorefrontHubView(vm: vm)
        }
    }

    // MARK: Toolbar

    private enum LauncherSection: Hashable { case library, stores }

    private var sectionBinding: Binding<LauncherSection> {
        Binding(
            get: { vm.showStorefrontsView ? .stores : .library },
            set: { section in
                switch section {
                case .stores:
                    vm.openStorefrontsHub()
                case .library:
                    vm.showStorefrontsView = false
                    vm.showGalleryView = true
                }
            }
        )
    }

    /// One tidy menu for every power-user tool, instead of a wall of toolbar icons.
    private var toolsMenu: some View {
        Menu {
            Button { vm.openControllers() } label: { Label("Controllers…", systemImage: "gamecontroller") }
            Button { vm.openSystemHealth() } label: { Label("System Health…", systemImage: "stethoscope") }
            Button { vm.openPrefixManager() } label: { Label("Manage Prefixes…", systemImage: "externaldrive") }
            Button { vm.openProfileBrowser() } label: {
                Label("Game Profiles (\(GameProfileRegistry.shared.profiles.count))…", systemImage: "person.2")
            }
            Button { vm.openCollectionsManager() } label: { Label("Collections…", systemImage: "folder") }
            Divider()
            Button { vm.openUpdates() } label: { Label("Check for Updates…", systemImage: "arrow.down.circle") }
            Divider()
            Button { vm.openAddPanel() } label: { Label("Add Local .exe…", systemImage: "plus") }
        } label: {
            Label("Tools", systemImage: "wrench.and.screwdriver")
        }
        .help("Controllers, system health, prefixes, profiles and more")
    }
}

// MARK: - Drop target overlay

/// Calm drop target: dimmed window, hairline dashed frame and one centred instruction card.
struct LauncherDropOverlay: View {
    var body: some View {
        ZStack {
            DMColor.canvas.opacity(0.72)
            RoundedRectangle(cornerRadius: DMRadius.xl, style: .continuous)
                .strokeBorder(DMColor.accent.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                .padding(DMSpacing.md)
            VStack(spacing: DMSpacing.sm) {
                Image(systemName: "arrow.down.doc")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(DMColor.accent)
                Text("Drop to add to your library")
                    .font(.system(size: 15, weight: .semibold))
                Text("Windows .exe files or game folders")
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkMuted)
            }
            .padding(.horizontal, DMSpacing.xxl)
            .padding(.vertical, DMSpacing.xl)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DMRadius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DMRadius.lg, style: .continuous).strokeBorder(DMColor.hairline))
        }
        .allowsHitTesting(false)
    }
}

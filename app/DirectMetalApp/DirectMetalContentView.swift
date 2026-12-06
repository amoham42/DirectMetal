import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Root launcher window: sidebar + detail split view, grouped toolbar, status bar, drop target and sheets.
// View model: DirectMetalGUI.swift · Design system: DirectMetalTheme.swift

// MARK: - Root view

struct DirectMetalContentView: View {
    @StateObject private var vm = DirectMetalViewModel()
    @StateObject private var peripherals = PeripheralMonitor()
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            NavigationSplitView {
                LibrarySidebar(vm: vm)
                    .navigationSplitViewColumnWidth(min: 250, ideal: 290, max: 400)
            } detail: {
                if vm.showGalleryView {
                    GamePosterGridView(vm: vm) { picked in
                        vm.selectedID = picked.id
                        vm.showGalleryView = false
                    }
                } else if let entry = vm.selectedEntry {
                    GameDetailView(vm: vm, peripherals: peripherals, entry: entry)
                        .id(entry.id)
                } else {
                    WelcomeView(vm: vm, peripherals: peripherals)
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Picker("View", selection: $vm.showGalleryView) {
                        Label("Inspector", systemImage: "sidebar.left").tag(false)
                        Label("Gallery", systemImage: "square.grid.2x2").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelStyle(.iconOnly)
                    .labelsHidden()
                    .fixedSize()
                    .help("Switch between Detail Inspector (⌘1) and Poster Gallery (⌘2)")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        vm.openCommandPalette()
                    } label: {
                        Label("Command Palette", systemImage: "command")
                    }
                    .help("Quick-Launch Command Palette (⌘K)")
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    ControlGroup {
                        Button {
                            vm.showPrefixManagerSheet = true
                        } label: {
                            Label("Prefixes", systemImage: "externaldrive")
                        }
                        .help("Prefixes: inspect, reset, or delete APFS copy-on-write prefixes (⇧⌘P)")
                        Button {
                            vm.showSystemHealthSheet = true
                        } label: {
                            Label("Health", systemImage: "stethoscope")
                        }
                        .help("Health: system diagnostics and shader cache maintenance (⌘D)")
                        Button {
                            vm.showControllerSheet = true
                        } label: {
                            Label("Controllers", systemImage: "gamecontroller")
                        }
                        .help("Controllers: remapping, dead zones, haptics and live input tester")
                    }
                    .labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .primaryAction) {
                    UpdateToolbarButton(vm: vm)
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

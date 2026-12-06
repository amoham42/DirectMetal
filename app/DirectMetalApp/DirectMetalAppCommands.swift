import AppKit
import SwiftUI

// App lifecycle delegate, primary WindowGroup scene, and native macOS menu bar
// commands + keyboard shortcuts extracted cleanly from DirectMetalGUI.swift.

/// Stops every warm wineserver this GUI started, so quitting leaves zero orphan daemons.
final class DirectMetalAppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        WineserverPool.stopAll()
    }
}

struct DirectMetalDesktopApp: App {
    @NSApplicationDelegateAdaptor(DirectMetalAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("DirectMetal") {
            DirectMetalContentView()
        }
        .defaultSize(width: 1200, height: 720)
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { DirectMetalCommands() }
    }
}

/// Native menu bar commands + keyboard shortcuts, routed to the key window's view model.
struct DirectMetalCommands: Commands {
    @FocusedObject private var vm: DirectMetalViewModel?

    private var modal: Bool { vm?.isPresentingModal ?? true }

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { vm?.openUpdates() }
                .keyboardShortcut("u", modifiers: .command)
                .disabled(vm == nil || (modal && vm?.showUpdatesSheet != true))
            Button("System Health & Cache…") { vm?.openSystemHealth() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(vm == nil || (modal && vm?.showSystemHealthSheet != true))
            Button("APFS Prefixes & Storage…") { vm?.openPrefixManager() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(vm == nil || (modal && vm?.showPrefixManagerSheet != true))
            Button("Save Backup Archives…") { vm?.openSaveBackups() }
                .disabled(vm == nil || (modal && vm?.showSaveBackupsSheet != true))
            Button("Launch History…") { vm?.openLaunchHistory() }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(vm == nil || (modal && vm?.showLaunchHistorySheet != true))
            Button("Community Game Profiles…") { vm?.openProfileBrowser() }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .disabled(vm == nil || (modal && vm?.showProfileBrowserSheet != true))
            Button("Metal Performance HUD…") { vm?.openHUDCustomizer() }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(vm == nil || (modal && vm?.showHUDCustomizerSheet != true))
            Button("Diagnose Launch Log…") { vm?.openLogTriage() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(vm == nil || (modal && vm?.showLogTriageSheet != true))
        }
        CommandGroup(replacing: .appSettings) {
            Button("Controllers…") { vm?.openControllers() }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(modal)
        }
        CommandGroup(after: .newItem) {
            Divider()
            Button("Add .exe or Game Folder…") { vm?.openAddPanel() }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(modal)
            Button("Scan Library") { vm?.scanLibrary() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(vm == nil || vm?.isScanning == true)
            Divider()
            Button("Export Library Backup…") { vm?.exportLibraryBackup() }
                .disabled(modal)
            Button("Import Library Backup…") { vm?.importLibraryBackup() }
                .disabled(modal)
            Divider()
            Button("Export Diagnostics Bundle…") { vm?.exportDiagnosticsBundle() }
                .disabled(modal)
            Button("Library Playtime & Stability Report…") { vm?.openLibraryReport() }
                .disabled(vm == nil || (modal && vm?.showLibraryReportSheet != true))
        }
        CommandMenu("Library") {
            Button("Quick Launch…") { vm?.openCommandPalette() }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(vm == nil || (modal && vm?.showCommandPalette != true))
            Button(vm?.selectedEntry.map { "Play \($0.title)" } ?? "Play Selected Game") { vm?.playSelected() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(modal || !(vm?.canPlaySelected ?? false))
            Button("Find Game…") { vm?.requestSearchFocus() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(vm == nil)
            Button("Game Collections…") { vm?.openCollectionsManager() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(vm == nil || (modal && vm?.showCollectionsSheet != true))
            Divider()
            Button("Library") { vm?.showStorefrontsView = false; vm?.showGalleryView = true }
                .keyboardShortcut("1", modifiers: .command)
                .disabled(vm == nil)
            Button("Game Page") { vm?.showStorefrontsView = false; vm?.showGalleryView = false }
                .keyboardShortcut("2", modifiers: .command)
                .disabled(vm == nil || vm?.selectedEntry == nil)
            Button("Stores") { vm?.openStorefrontsHub() }
                .keyboardShortcut("3", modifiers: .command)
                .disabled(vm == nil)
            Divider()
            Picker("Filter", selection: Binding(get: { vm?.libraryFilter ?? .all },
                                                set: { vm?.libraryFilter = $0 })) {
                ForEach(LibraryFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .disabled(vm == nil)
            Picker("Sort By", selection: Binding(get: { vm?.librarySort ?? .recent },
                                                 set: { vm?.librarySort = $0 })) {
                ForEach(LibrarySort.allCases) { Text($0.rawValue).tag($0) }
            }
            .disabled(vm == nil)
            Divider()
            Button("Show in Finder") {
                if let vm, let e = vm.selectedEntry { vm.revealInFinder(e) }
            }
            .disabled(vm?.selectedEntry == nil)
            Button("Create Spotlight / Dock Shortcut") {
                if let vm, let e = vm.selectedEntry { vm.createGameShortcut(e) }
            }
            .disabled(vm?.selectedEntry == nil)
            Button("Inspect Launch Plan…") { vm?.openLaunchPlan() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(vm?.selectedEntry == nil || (modal && vm?.showLaunchPlanSheet != true))
            Button("Save / Export Custom Profile…") { vm?.openCustomProfileEditor() }
                .disabled(vm?.selectedEntry == nil || (modal && vm?.showCustomProfileEditorSheet != true))
            Button("Re-inspect Executable") {
                if let vm, let e = vm.selectedEntry { vm.reinspect(e) }
            }
            .disabled(vm?.selectedEntry == nil)
            Button("Copy Last Launch Report") {
                if let vm, let id = vm.selectedID, let d = vm.lastLaunches[id] { vm.copyLaunchReport(d) }
            }
            .disabled(vm?.selectedID.flatMap { vm?.lastLaunches[$0] } == nil)
            Divider()
            Button("Remove from Library…") { vm?.showRemoveConfirm = true }
                .disabled(modal || vm?.selectedEntry == nil)
        }
    }
}

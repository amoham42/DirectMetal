import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Launcher view model. Root split view & toolbar: DirectMetalContentView.swift ·
// Sidebar/detail/welcome: GameDetailAndSidebarViews.swift · Components: LauncherComponents.swift ·
// Updates/runtime/cache: UpdatesAndRuntimeSheets.swift · Controllers: ControllerMappingSheet.swift ·
// Storefronts, live auto-sync, toasts & crash recovery: DirectMetalStorefrontSync.swift

// MARK: - View model

@MainActor
final class DirectMetalViewModel: ObservableObject {
    @Published var gpuInfo: MetalHardwareInfo = RuntimeLauncher.queryHardwareInfo()
    @Published var runtimePaths: RuntimePaths? = try? RuntimeLauncher.resolveRuntimePaths()
    @Published var library: [GameLibraryEntry] = []
    @Published var selectedID: String? {
        didSet {
            if selectedID != oldValue { prewarmSelectedPrefix() }
        }
    }
    @Published var searchText: String = ""
    @Published var prefixes: [String] = []
    @Published var cacheSummary: ShaderCacheSummary = RuntimeLauncher.queryShaderCache()
    @Published var attestationStatus: AttestationStatus?
    @Published var attestationKeyId: String = ""
    @Published var attestationVerified: Bool = false
    @Published var attestationRunning: Bool = false
    @Published var statusMessage: String = "Ready"
    @Published var runningGameID: String?
    @Published var installingGameID: String?
    @Published var launchStatusText: String = ""
    @Published var isScanning: Bool = false
    @Published var isCacheBusy: Bool = false
    @Published var showImportSheet: Bool = false
    @Published var importSource: String = ""
    @Published var importAllowCrossBuild: Bool = false
    @Published var showRemoveConfirm: Bool = false
    // Lite first-run runtime installation
    @Published var runtimeInstallRunning: Bool = false
    @Published var runtimeInstallPhase: String = ""
    @Published var runtimeInstallFraction: Double = -1
    @Published var runtimeInstallBytes: Int64 = 0
    @Published var runtimeInstallTotal: Int64 = -1
    @Published var runtimeInstallError: String?
    // GitHub Releases update check (user-triggered)
    @Published var updateChecking: Bool = false
    @Published var updateResult: UpdateCheckResult?
    // Updates sheet: DirectMetal app (.dmg self-update) + MetalSharp-Wine runtime
    @Published var showUpdatesSheet: Bool = false
    @Published var dualStatus: DualUpdateStatus?
    @Published var appUpdateRunning: Bool = false
    @Published var appUpdatePhase: String = ""
    @Published var appUpdateFraction: Double = -1
    @Published var appUpdateBytes: Int64 = 0
    @Published var appUpdateTotal: Int64 = -1
    @Published var appUpdateError: String?
    @Published var appUpdateInstalledURL: URL?
    @Published var runtimeUpdateRunning: Bool = false
    @Published var runtimeUpdatePhase: String = ""
    @Published var runtimeUpdateFraction: Double = -1
    @Published var runtimeUpdateError: String?
    @Published var runtimeUpdateDone: String?
    // Controller remapping sheet
    @Published var showControllerSheet: Bool = false
    // System health & shader cache maintenance sheet
    @Published var showSystemHealthSheet: Bool = false
    // APFS prefix manager & storage inspector sheet
    @Published var showPrefixManagerSheet: Bool = false
    // Quick-Launch Command Palette (⌘K)
    @Published var showCommandPalette: Bool = false
    // Structured Launch History sheet (⇧⌘H)
    @Published var showLaunchHistorySheet: Bool = false
    // Community Game Profiles browser sheet (⇧⌘B)
    @Published var showProfileBrowserSheet: Bool = false
    // Dry-run Launch Plan Inspector sheet (⇧⌘I)
    @Published var showLaunchPlanSheet: Bool = false
    // Live Metal Performance HUD customizer sheet (⇧⌘M)
    @Published var showHUDCustomizerSheet: Bool = false
    // Interactive Launch Log Crash Triage sheet (⇧⌘L)
    @Published var showLogTriageSheet: Bool = false
    // Custom local game profile overlay & PR snippet editor sheet
    @Published var showCustomProfileEditorSheet: Bool = false
    // Privacy-safe Library Playtime & Compatibility Report sheet
    @Published var showLibraryReportSheet: Bool = false
    // User Game Collections & Tagging Manager sheet (⇧⌘C)
    @Published var showCollectionsSheet: Bool = false
    // Save Backup Archive Browser & SHA-256 Verifier sheet
    @Published var showSaveBackupsSheet: Bool = false
    // Visual Library shelf is the default view; clicking a game opens its Game Page.
    @Published var showGalleryView: Bool = true
    // Storefronts Hub (Connect Steam, Epic Games, GOG, Battle.net, Ubisoft Connect)
    @Published var showStorefrontsView: Bool = false
    @Published var storefrontStatuses: [StorefrontKind: StorefrontStatus] = [:]
    @Published var activeStorefrontTask: StorefrontKind? = nil {
        didSet {
            if activeStorefrontTask != oldValue { updateStorefrontManifestPolling() }
        }
    }
    @Published var storefrontTaskPhase: String = ""
    @Published var storefrontTaskFraction: Double = -1
    @Published var storefrontTaskError: String? = nil
    @Published var activeStoreFilter: StorefrontKind? = nil
    // Sidebar quick filter + sort (sort order persists across launches)
    @Published var libraryFilter: LibraryFilter = .all
    @Published var collections: [GameCollection] = []
    @Published var activeCollectionID: String? = nil
    @Published var librarySort: LibrarySort =
        LibrarySort(rawValue: UserDefaults.standard.string(forKey: LibrarySort.defaultsKey) ?? "") ?? .recent {
        didSet { UserDefaults.standard.set(librarySort.rawValue, forKey: LibrarySort.defaultsKey) }
    }
    /// Bumped by ⌘F; the library shelf focuses its search field on change (or when it next appears).
    @Published var searchFocusRequest: Int = 0
    var searchFocusPending = false
    /// Most recent launch per game ID, for the "Last Launch Diagnostics" drawer.
    @Published var lastLaunches: [String: LaunchDiagnostics] = [:]
    /// Floating glass toast feedback (DirectMetalFeedbackViews.swift); auto-dismisses after 2.8 s.
    @Published var toastCenter = DMToastCenter()
    var toastAction: (() -> Void)?
    /// Games whose failed-launch Recovery Card the user dismissed (cleared on the next launch).
    @Published var dismissedRecoveryIDs: Set<String> = []

    // Live auto-sync state (DirectMetalStorefrontSync.swift)
    var quietSyncThrottle = QuietSyncThrottle()
    var quietSyncInFlight = false
    var storefrontPollTimer: Timer?
    var lastStoreFingerprint: String?
    var lifecycleObservers: [NSObjectProtocol] = []

    private let manager = GameLibraryManager()
    /// Shared with the storefront / live-sync extension.
    var libraryManager: GameLibraryManager { manager }

    /// Community profile that seeded `entry` (for the preset pill), if any.
    func profile(for entry: GameLibraryEntry) -> GameProfile? {
        manager.profileRegistry.profile(id: entry.profileID)
    }

    init() {
        library = manager.load()
        selectedID = library.max(by: { ($0.lastPlayedUtc ?? "") < ($1.lastPlayedUtc ?? "") })?.id ?? library.first?.id
        reloadCollections()
        refreshPrefixes()
        refreshStorefronts()
        // Let the window appear first: attestation spawns subprocesses / Secure Enclave work.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.runAttestationCheck()
        }
        if library.isEmpty {
            scanLibrary()
        }
        prewarmSelectedPrefix()
        startLiveLibrarySync()
    }

    // MARK: Derived state

    var gpuSummary: String {
        "\(gpuInfo.gpuName) • \(gpuInfo.supportsMetal4 ? "Metal 4" : (gpuInfo.supportsMetal3 ? "Metal 3" : "Metal"))"
    }

    /// Library entries matching the search text (before the quick filter), in stored order.
    var searchMatches: [GameLibraryEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return library }
        return library.filter { e in
            e.title.localizedCaseInsensitiveContains(q)
                || e.exePath.localizedCaseInsensitiveContains(q)
                || (e.storeSource?.localizedCaseInsensitiveContains(q) ?? false)
                || e.detectedAPIs.contains(where: { $0.localizedCaseInsensitiveContains(q) })
                || LauncherStyle.apiBadges(for: e).contains(where: { $0.text.localizedCaseInsensitiveContains(q) })
        }
    }

    /// Active user collection selected in the sidebar/gallery filter bar, if any.
    var activeCollection: GameCollection? {
        guard let id = activeCollectionID else { return nil }
        return collections.first(where: { $0.id == id })
    }

    /// What the library shows: search, then storefront filter, then quick filter, then active collection, then sort order.
    var filteredLibrary: [GameLibraryEntry] {
        var matches = searchMatches.filter(libraryFilter.matches)
        if let store = activeStoreFilter {
            matches = matches.filter { ($0.storeSource ?? "").lowercased() == store.storeSourceKey }
        }
        if let col = activeCollection {
            let memberIDs = Set(col.gameIDs)
            matches = matches.filter { memberIDs.contains($0.id) }
        }
        return librarySort.sorted(matches)
    }

    /// Number of games in the library belonging to a specific storefront.
    func storeGameCount(_ kind: StorefrontKind) -> Int {
        library.reduce(0) { $0 + (($1.storeSource ?? "").lowercased() == kind.storeSourceKey ? 1 : 0) }
    }

    var connectedStorefrontNames: [String] {
        StorefrontKind.allCases.compactMap { kind in
            storefrontStatuses[kind]?.isConnected == true ? kind.shortName : nil
        }
    }

    /// Chip counts reflect the current search so they always match what a click would show.
    func filterCount(_ filter: LibraryFilter) -> Int {
        searchMatches.reduce(0) { $0 + (filter.matches($1) ? 1 : 0) }
    }

    /// Collection pill count reflects current search + quick filter.
    func collectionCount(_ collection: GameCollection) -> Int {
        let memberIDs = Set(collection.gameIDs)
        return searchMatches.reduce(0) { $0 + (libraryFilter.matches($1) && memberIDs.contains($1.id) ? 1 : 0) }
    }

    var isFiltering: Bool {
        libraryFilter != .all || activeCollectionID != nil || activeStoreFilter != nil
            || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func clearFilters() {
        libraryFilter = .all
        activeCollectionID = nil
        activeStoreFilter = nil
        searchText = ""
    }

    func reloadCollections() {
        collections = GameCollectionsManager().load().collections
        if let activeID = activeCollectionID, !collections.contains(where: { $0.id == activeID }) {
            activeCollectionID = nil
        }
    }

    func toggleGame(_ entry: GameLibraryEntry, inCollection collectionID: String) {
        do {
            let res = try GameCollectionsManager().toggleGame(entry.id, in: collectionID)
            reloadCollections()
            statusMessage = res.isMember
                ? "Added \(entry.title) to “\(res.collection.name)”."
                : "Removed \(entry.title) from “\(res.collection.name)”."
            showToast(res.isMember ? "Added to “\(res.collection.name)”" : "Removed from “\(res.collection.name)”",
                      systemImage: res.isMember ? "folder.fill.badge.plus" : "folder.badge.minus", tone: .neutral)
        } catch {
            statusMessage = "Could not update collection: \(error.localizedDescription)"
            showToast("Couldn’t update collection", systemImage: "exclamationmark.triangle.fill", tone: .warning)
        }
    }

    var selectedEntry: GameLibraryEntry? {
        guard let id = selectedID else { return nil }
        return library.first(where: { $0.id == id })
    }

    var isRunning: Bool { runningGameID != nil }

    var isPresentingModal: Bool {
        showImportSheet || showUpdatesSheet || showControllerSheet || showSystemHealthSheet
            || showPrefixManagerSheet || showCommandPalette || showLaunchHistorySheet
            || showProfileBrowserSheet || showLaunchPlanSheet || showHUDCustomizerSheet
            || showLogTriageSheet || showCustomProfileEditorSheet || showLibraryReportSheet
            || showCollectionsSheet || showSaveBackupsSheet || showRemoveConfirm
    }

    var canPlaySelected: Bool {
        selectedEntry != nil && !isRunning && runtimePaths != nil
    }

    // MARK: Menu commands

    func playSelected() {
        guard let entry = selectedEntry else {
            showToast("Select a game first", systemImage: "gamecontroller", tone: .neutral)
            return
        }
        play(entry)
    }

    func requestSearchFocus() {
        searchFocusPending = true
        showStorefrontsView = false
        showGalleryView = true
        searchFocusRequest &+= 1
    }

    func openControllers() {
        guard !isPresentingModal else { return }
        showControllerSheet = true
    }

    /// ⌘D: open the System Health & Shader Cache sheet.
    func openSystemHealth() {
        guard !isPresentingModal || showSystemHealthSheet else { return }
        showSystemHealthSheet = true
    }

    /// ⇧⌘P: open the APFS Prefix Manager & Storage Inspector sheet.
    func openPrefixManager() {
        guard !isPresentingModal || showPrefixManagerSheet else { return }
        showPrefixManagerSheet = true
    }

    /// ⌘K: open (or toggle) the Quick-Launch Command Palette.
    func openCommandPalette() {
        if showCommandPalette {
            showCommandPalette = false
            return
        }
        guard !isPresentingModal else { return }
        showCommandPalette = true
    }

    /// ⇧⌘H: open the Launch History sheet.
    func openLaunchHistory() {
        guard !isPresentingModal || showLaunchHistorySheet else { return }
        showLaunchHistorySheet = true
    }

    /// ⇧⌘B: open the Community Game Profiles Browser sheet.
    func openProfileBrowser() {
        guard !isPresentingModal || showProfileBrowserSheet else { return }
        showProfileBrowserSheet = true
    }

    /// ⇧⌘I: open the dry-run Launch Plan Inspector sheet for the selected game.
    func openLaunchPlan() {
        guard selectedEntry != nil else { return }
        guard !isPresentingModal || showLaunchPlanSheet else { return }
        showLaunchPlanSheet = true
    }

    /// ⇧⌘M: open the Live Metal Performance HUD customizer sheet.
    func openHUDCustomizer() {
        guard !isPresentingModal || showHUDCustomizerSheet else { return }
        showHUDCustomizerSheet = true
    }

    /// ⇧⌘L: open the interactive Launch Log Crash Triage sheet.
    func openLogTriage() {
        guard !isPresentingModal || showLogTriageSheet else { return }
        showLogTriageSheet = true
    }

    /// Open the Custom Profile Overlay & Community PR Exporter sheet for the selected game.
    func openCustomProfileEditor() {
        guard selectedEntry != nil else { return }
        guard !isPresentingModal || showCustomProfileEditorSheet else { return }
        showCustomProfileEditorSheet = true
    }

    /// Open the privacy-safe Library Playtime & Compatibility Report sheet.
    func openLibraryReport() {
        guard !isPresentingModal || showLibraryReportSheet else { return }
        showLibraryReportSheet = true
    }

    /// ⇧⌘C: open the Game Collections & Tagging Manager sheet.
    func openCollectionsManager() {
        guard !isPresentingModal || showCollectionsSheet else { return }
        showCollectionsSheet = true
    }

    /// Open the Save Backup Archive Browser & SHA-256 Verifier sheet.
    func openSaveBackups() {
        guard !isPresentingModal || showSaveBackupsSheet else { return }
        showSaveBackupsSheet = true
    }

    /// ⌘U: open the Updates sheet and re-check GitHub Releases.
    func openUpdates() {
        guard !isPresentingModal || showUpdatesSheet else { return }
        showUpdatesSheet = true
        checkForUpdates()
    }

    func copyLaunchReport(_ diagnostics: LaunchDiagnostics) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(diagnostics.markdownReport, forType: .string)
        statusMessage = "Copied \(diagnostics.title) launch diagnostics — paste it into a GitHub issue."
        showToast("Copied launch diagnostics", systemImage: "doc.on.doc.fill", tone: .accent)
    }

    // MARK: Per-game settings (auto-persisted)

    func binding<T>(_ entry: GameLibraryEntry, _ keyPath: WritableKeyPath<GameLibraryEntry, T>) -> Binding<T> {
        Binding(
            get: { self.library.first(where: { $0.id == entry.id })?[keyPath: keyPath] ?? entry[keyPath: keyPath] },
            set: { newValue in self.update(entry.id) { $0[keyPath: keyPath] = newValue } }
        )
    }

    func update(_ id: String, _ mutate: (inout GameLibraryEntry) -> Void) {
        guard let idx = library.firstIndex(where: { $0.id == id }) else { return }
        var e = library[idx]
        mutate(&e)
        guard e != library[idx] else { return }
        library[idx] = e
        manager.save(library)
    }

    @discardableResult
    func syncLibraryProfiles(
        registry: GameProfileRegistry = .shared,
        overwriteCustomized: Bool = false
    ) -> ProfileBatchSyncReport {
        var updated = library
        let report = ProfileBatchSync.sync(
            library: &updated,
            registry: registry,
            overwriteCustomized: overwriteCustomized,
            dryRun: false
        )
        if report.appliedCount > 0 {
            library = updated
            manager.save(library)
        }
        if report.appliedCount > 0 {
            statusMessage = "Synced \(report.appliedCount) game\(report.appliedCount == 1 ? "" : "s") with community profiles (\(report.skippedCustomizedCount) customized preserved)."
            showToast("Synced \(report.appliedCount) game profile\(report.appliedCount == 1 ? "" : "s")",
                      systemImage: "sparkles", tone: .success)
        } else if report.skippedCustomizedCount > 0 {
            statusMessage = "All \(report.alreadyMatchedCount) matched games up to date (\(report.skippedCustomizedCount) customized preserved)."
            showToast("Game profiles are up to date", systemImage: "checkmark.circle.fill", tone: .neutral)
        } else {
            statusMessage = "Library already synced with community profiles (\(report.alreadyMatchedCount) matched)."
            showToast("Game profiles are up to date", systemImage: "checkmark.circle.fill", tone: .neutral)
        }
        return report
    }

    func toggleFavorite(_ entry: GameLibraryEntry) {
        let nowFav = !(library.first(where: { $0.id == entry.id })?.isFavorite ?? entry.isFavorite)
        update(entry.id) { $0.isFavorite = nowFav }
        statusMessage = nowFav ? "Pinned \(entry.title) to Favorites." : "Removed \(entry.title) from Favorites."
        showToast(nowFav ? "Added to Favorites" : "Removed from Favorites",
                  systemImage: nowFav ? "star.fill" : "star.slash", tone: nowFav ? .accent : .neutral)
    }

    // MARK: Library actions

    func reloadLibrary(select id: String? = nil) {
        library = manager.load()
        if let id { selectedID = id }
        if let sel = selectedID, !library.contains(where: { $0.id == sel }) {
            selectedID = library.first?.id
        }
    }

    func refreshPrefixes() {
        prefixes = PrefixManager().listPrefixes()
        refreshShaderCache()
    }

    func refreshShaderCache() {
        cacheSummary = RuntimeLauncher.queryShaderCache()
    }

    func scanLibrary(extraDirs: [String] = []) {
        guard !isScanning else {
            showToast("Already syncing libraries…", systemImage: "arrow.clockwise", tone: .neutral)
            return
        }
        let hadExistingLibrary = !library.isEmpty
        isScanning = true
        statusMessage = extraDirs.isEmpty
            ? "Scanning prefixes, Steam libraries and game folders…"
            : "Scanning \(extraDirs.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", "))…"
        if hadExistingLibrary || !extraDirs.isEmpty {
            showToast("Syncing libraries…", systemImage: "arrow.clockwise", tone: .accent)
        }
        let before = Set(library.map(\.id))
        DispatchQueue.global(qos: .userInitiated).async {
            let result = GameLibraryManager().scanKnownLocations(extraDirs: extraDirs)
            DispatchQueue.main.async {
                GameArtworkManager.shared.invalidate()
                // One spring transaction: the skeleton cross-fades into the shelf and new cards settle in.
                DMMotion.perform(DMMotion.gentle) {
                    self.isScanning = false
                    self.library = result
                }
                let added = result.filter { !before.contains($0.id) }
                if let first = added.first, !extraDirs.isEmpty || self.selectedID == nil {
                    self.selectedID = first.id
                } else if self.selectedID == nil {
                    self.selectedID = result.first?.id
                }
                self.statusMessage = added.isEmpty
                    ? "Library up to date (\(result.count) game\(result.count == 1 ? "" : "s"))."
                    : "Synced \(added.count) new game\(added.count == 1 ? "" : "s") (\(result.count) total)."
                if !added.isEmpty, !before.isEmpty || !extraDirs.isEmpty {
                    self.showToast(LibrarySyncMerge.toastMessage(added: added), systemImage: "sparkles", tone: .success)
                } else if hadExistingLibrary || !extraDirs.isEmpty {
                    self.showToast("Library up to date (\(result.count) game\(result.count == 1 ? "" : "s"))",
                                   systemImage: "checkmark.circle.fill", tone: .neutral)
                }
                self.refreshStorefronts()
            }
        }
    }

    func addExe(path: String) {
        do {
            let entry = try manager.addOrUpdate(exePath: path)
            reloadLibrary(select: entry.id)
            searchText = ""
            let apis = entry.detectedAPIs.isEmpty ? "Win32" : entry.detectedAPIs.joined(separator: " + ")
            statusMessage = "Added \(entry.title) — \(entry.architecture) (\(apis)); zero-config Metal pipeline ready."
            showToast("Added \(entry.title)", systemImage: "plus.circle.fill", tone: .success)
        } catch {
            statusMessage = "Could not add \(URL(fileURLWithPath: path).lastPathComponent): \(error)"
            showToast("Couldn’t add \(URL(fileURLWithPath: path).lastPathComponent)",
                      systemImage: "exclamationmark.triangle.fill", tone: .warning)
        }
    }

    func openAddPanel() {
        let panel = NSOpenPanel()
        panel.title = "Add Windows Games"
        panel.message = "Choose a game .exe, or a game folder to scan."
        panel.allowedContentTypes = [UTType(filenameExtension: "exe") ?? .data, .folder]
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        ingest(urls: panel.urls)
    }

    func ingest(urls: [URL]) {
        var dirs: [String] = []
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                dirs.append(url.path)
            } else if url.pathExtension.lowercased() == "exe" {
                addExe(path: url.path)
            } else {
                statusMessage = "Ignored \(url.lastPathComponent) — drop a Windows .exe or a game folder."
                showToast("Drop a Windows .exe or game folder", systemImage: "exclamationmark.triangle.fill", tone: .warning)
            }
        }
        if !dirs.isEmpty { scanLibrary(extraDirs: dirs) }
    }

    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let usable = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        guard !usable.isEmpty else { return false }
        for provider in usable {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async {
                    self.ingest(urls: [url])
                }
            }
        }
        return true
    }

    func removeSelected() {
        guard let entry = selectedEntry else { return }
        let ordered = filteredLibrary
        let nextID: String? = {
            guard let i = ordered.firstIndex(where: { $0.id == entry.id }) else { return nil }
            if i + 1 < ordered.count { return ordered[i + 1].id }
            return i > 0 ? ordered[i - 1].id : nil
        }()
        if manager.remove(idOrTitle: entry.id) {
            DMMotion.perform(DMMotion.gentle) {
                library = manager.load()
                selectedID = nextID
            }
            statusMessage = "Removed \(entry.title) from the library (prefix and shader cache kept)."
            showToast("Removed \(entry.title)", systemImage: "trash.fill", tone: .neutral)
        }
    }

    func reinspect(_ entry: GameLibraryEntry) {
        do {
            let updated = try manager.addOrUpdate(exePath: entry.exePath)
            reloadLibrary(select: updated.id)
            statusMessage = "Re-inspected \(updated.title): \(updated.architecture) \(updated.detectedAPIs.joined(separator: " + "))."
            showToast("Re-inspected \(updated.title)", systemImage: "checkmark.circle.fill", tone: .success)
        } catch {
            statusMessage = "Inspect error: \(error)"
            showToast("Couldn’t inspect \(entry.title)", systemImage: "exclamationmark.triangle.fill", tone: .warning)
        }
    }

    func revealInFinder(_ entry: GameLibraryEntry) {
        guard entry.isExecutableInstalled else {
            showToast("\(entry.title) isn’t installed on disk yet",
                      systemImage: "folder.badge.questionmark", tone: .warning)
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.exePath)])
    }

    func createGameShortcut(_ entry: GameLibraryEntry) {
        let targetDir = ShortcutExporter.defaultShortcutsDirectory()
        do {
            let res = try ShortcutExporter.exportAppBundle(for: entry, into: targetDir, overwrite: true)
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: res.outputPath)])
            statusMessage = "Created Spotlight/Dock shortcut for \(entry.title) in ~/Applications/DirectMetal Games."
            showToast("Dock shortcut created", systemImage: "arrow.up.forward.app.fill", tone: .success)
        } catch {
            statusMessage = "Could not create shortcut for \(entry.title): \(error)"
            showToast("Couldn’t create shortcut", systemImage: "exclamationmark.triangle.fill", tone: .warning)
        }
    }

    func exportLibraryBackup() {
        let panel = NSSavePanel()
        panel.title = "Export Library Backup"
        panel.message = "Save a portable JSON snapshot of your game settings and controller profiles."
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "DirectMetal-Library-Backup.json"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let backup = try manager.exportBackup(to: url)
            let gameCount = backup.games.count
            let profileCount = backup.controllerProfiles.count
            statusMessage = "Exported library backup (\(gameCount) game\(gameCount == 1 ? "" : "s"), \(profileCount) controller profile\(profileCount == 1 ? "" : "s")) to \(url.lastPathComponent)."
            showToast("Exported backup (\(gameCount) games)", systemImage: "checkmark.circle.fill", tone: .success)
        } catch {
            statusMessage = "Library backup export failed: \(error)"
            showToast("Backup export failed", systemImage: "exclamationmark.triangle.fill", tone: .warning)
        }
    }

    func importLibraryBackup() {
        let panel = NSOpenPanel()
        panel.title = "Import Library Backup"
        panel.message = "Choose a DirectMetal library backup (.json). Existing games and controller profiles are preserved."
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let summary = try manager.importBackup(from: url, overwriteExisting: false)
            reloadLibrary()
            let controllerCount = summary.controllerProfilesRestored
            statusMessage = "Imported backup from \(url.lastPathComponent) — \(summary.added) added, \(summary.skipped) skipped, \(controllerCount) controller profile\(controllerCount == 1 ? "" : "s") restored."
            showToast("Imported \(summary.added) game\(summary.added == 1 ? "" : "s") from backup",
                      systemImage: "checkmark.circle.fill", tone: .success)
        } catch {
            statusMessage = "Library backup import failed: \(error)"
            showToast("Backup import failed", systemImage: "exclamationmark.triangle.fill", tone: .warning)
        }
    }

    func exportDiagnosticsBundle() {
        let panel = NSSavePanel()
        panel.title = "Export Diagnostics Support Bundle"
        panel.message = "Save a privacy-redacted .tar.gz archive (hardware, redacted library summary, launch history, prefix & cache metadata) for GitHub bug reports."
        panel.allowedContentTypes = [UTType.gzip]
        panel.nameFieldStringValue = "DirectMetal-Support-Bundle.tar.gz"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        statusMessage = "Building privacy-redacted diagnostics support bundle…"
        showToast("Exporting diagnostics bundle…", systemImage: "doc.zipper", tone: .accent)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let res = try SupportBundleExporter.exportBundle(to: url.path)
                DispatchQueue.main.async {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: res.archivePath)])
                    self.statusMessage = "Exported diagnostics bundle (\(res.includedFiles.count) files, paths redacted) to \(url.lastPathComponent)."
                    self.showToast("Exported diagnostics bundle", systemImage: "checkmark.circle.fill", tone: .success)
                }
            } catch {
                DispatchQueue.main.async {
                    self.statusMessage = "Diagnostics bundle export failed: \(error)"
                    self.showToast("Diagnostics export failed", systemImage: "exclamationmark.triangle.fill", tone: .warning)
                }
            }
        }
    }

    // MARK: Launch

    func play(_ entry: GameLibraryEntry) {
        if let activeID = runningGameID {
            let activeTitle = library.first(where: { $0.id == activeID })?.title ?? "Another game"
            showToast("\(activeTitle) is already running", systemImage: "play.circle.fill", tone: .neutral)
            return
        }
        if installingGameID != nil {
            showToast("Opening Steam — please wait…", systemImage: "arrow.down.circle", tone: .neutral)
            return
        }
        guard runtimePaths != nil else {
            statusMessage = "DirectMetal runtime not installed."
            showToast("Install the DirectMetal runtime first", systemImage: "exclamationmark.triangle.fill", tone: .warning)
            return
        }
        guard let current = library.first(where: { $0.id == entry.id }) else {
            showToast("\(entry.title) is no longer in your library", systemImage: "exclamationmark.triangle.fill", tone: .warning)
            return
        }
        guard current.isExecutableInstalled else {
            if let appID = current.steamAppID, SteamLibraryLocator.isAppID(appID) {
                installSteamGame(current, appID: appID)
            } else {
                statusMessage = "Executable missing: \(current.exePath)"
                showToast("\(current.title) isn’t installed — executable not found",
                          systemImage: "exclamationmark.triangle.fill", tone: .warning,
                          actionLabel: "Locate…") { [weak self] in
                    self?.openAddPanel()
                }
            }
            return
        }
        manager.recordLaunch(id: current.id)
        reloadLibrary()
        dismissedRecoveryIDs.remove(current.id)
        runningGameID = current.id
        launchStatusText = "Launching \(current.title)…"
        statusMessage = "Launching \(current.title) — cloning APFS prefix “\(current.launchPrefixName)” & starting DirectMetal…"
        showToast("Launching \(current.title)…", systemImage: "play.circle.fill", tone: .accent)
        let startedAt = Date()
        let gpu = gpuSummary

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, self.runningGameID == current.id else { return }
            self.launchStatusText = "Playing \(current.title)"
        }

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let result = try RuntimeLauncher.runExecutable(
                    exePath: current.exePath,
                    prefixName: current.launchPrefixName,
                    extraArgs: current.extraArgList,
                    enableHUD: current.enableHUD,
                    upscaleMode: current.launchUpscaleMode,
                    engine: current.engine,
                    dx9Backend: current.dx9Backend,
                    perfProfile: current.perfProfile,
                    retinaMode: current.retinaMode,
                    sandboxed: current.enableSandbox,
                    warmServerSeconds: 180,
                    controllerProfileKey: current.id,
                    fpsCap: current.fpsCap,
                    customEnv: current.customEnvDictionary
                )
                let diagnostics = LaunchDiagnostics.capture(entry: current, startedAt: startedAt, result: result,
                                                            failure: nil, gpuSummary: gpu)
                LaunchHistoryStore().append(LaunchHistoryEntry(from: diagnostics, fpsCap: current.fpsCap,
                                                               upscaleMode: current.upscaleMode))
                DispatchQueue.main.async {
                    self.runningGameID = nil
                    self.launchStatusText = ""
                    self.manager.recordSessionDuration(id: current.id, seconds: result.elapsedSeconds)
                    self.reloadLibrary()
                    self.lastLaunches[current.id] = diagnostics
                    self.refreshPrefixes()
                    self.statusMessage = String(
                        format: "%@ finished (exit=%d) in %.1f s [engine=%@, CoW=%.2f ms%@]",
                        current.title, result.exitCode, result.elapsedSeconds, result.activeEngine, result.cloneMs,
                        result.sandboxed ? ", seatbelt" : ""
                    )
                    if LaunchRecovery.isFailure(exitCode: result.exitCode, failure: nil) {
                        self.showToast("\(current.title) closed unexpectedly (exit \(result.exitCode))",
                                       systemImage: "exclamationmark.triangle.fill", tone: .danger,
                                       actionLabel: "Details") { [weak self] in
                            self?.openGameDetailsAndTriage(current.id)
                        }
                    } else if result.elapsedSeconds < 3.0 {
                        self.showToast("\(current.title) exited right away — check Steam or logs",
                                       systemImage: "exclamationmark.triangle.fill", tone: .warning,
                                       actionLabel: "Details") { [weak self] in
                            self?.openGameDetailsAndTriage(current.id)
                        }
                    } else {
                        self.showToast("\(current.title) closed", systemImage: "checkmark.circle.fill", tone: .neutral)
                    }
                }
            } catch {
                let diagnostics = LaunchDiagnostics.capture(entry: current, startedAt: startedAt, result: nil,
                                                            failure: "\(error)", gpuSummary: gpu)
                LaunchHistoryStore().append(LaunchHistoryEntry(from: diagnostics, fpsCap: current.fpsCap,
                                                               upscaleMode: current.upscaleMode))
                DispatchQueue.main.async {
                    self.runningGameID = nil
                    self.launchStatusText = ""
                    self.lastLaunches[current.id] = diagnostics
                    self.statusMessage = "Launch failed: \(error)"
                    self.showToast("Couldn’t start \(current.title)", systemImage: "exclamationmark.triangle.fill",
                                   tone: .danger, actionLabel: "Details") { [weak self] in
                        self?.openGameDetailsAndTriage(current.id)
                    }
                }
            }
        }
    }

    // MARK: Warm launch pool

    /// Fire-and-forget warm wineserver for the selected game's existing prefix => Play starts in ~220 ms.
    func prewarmSelectedPrefix() {
        guard runningGameID == nil,
              let entry = selectedEntry,
              entry.engine != .rosetta,
              !entry.enableSandbox,
              let ws = runtimePaths?.arm64ecWineserverBin else { return }
        let prefix = PrefixManager().prefixURL(named: entry.launchPrefixName)
        DispatchQueue.global(qos: .utility).async {
            guard FileManager.default.fileExists(atPath: prefix.path) else { return }
            WineserverPool.warm(prefixURL: prefix, wineserverBin: ws, persistSeconds: 180)
        }
    }

    // MARK: Attestation

    func runAttestationCheck() {
        guard !attestationRunning else { return }
        attestationRunning = true
        let sandbox = selectedEntry?.enableSandbox ?? false
        DispatchQueue.global(qos: .utility).async {
            let st = DirectMetalAttestation.collectStatus(sandboxActive: sandbox)
            let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            let bundleResult = try? DirectMetalAttestation.generateSignedBundle(status: st, nonceHex: nonce)
            var keyId = ""
            if let json = bundleResult?.json,
               let data = json.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let k = obj["key_id_sha256"] as? String {
                keyId = k
            }
            let ok = bundleResult?.verified ?? false
            DispatchQueue.main.async {
                self.attestationStatus = st
                self.attestationKeyId = keyId
                self.attestationVerified = ok
                self.attestationRunning = false
            }
        }
    }
}

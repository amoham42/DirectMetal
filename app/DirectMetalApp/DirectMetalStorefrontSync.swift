import AppKit
import SwiftUI

// Storefront connections, live auto-sync (app re-activation + open-store manifest polling), floating toast
// state and failed-launch recovery for DirectMetalViewModel. Pure, unit-tested helpers live at the top;
// views: DirectMetalFeedbackViews.swift · view model core: DirectMetalGUI.swift

// MARK: - Toast state (pure)

struct DMToast: Identifiable, Equatable {
    let id: UUID
    let message: String
    let systemImage: String
    let tone: DMTone
    var actionLabel: String? = nil
}

/// One toast at a time: a newer toast replaces the current one, and a stale auto-dismiss timer can never
/// dismiss the toast that replaced it.
struct DMToastCenter: Equatable {
    static let autoDismissSeconds: Double = 2.8
    static let extendedDismissSeconds: Double = 4.5

    private(set) var current: DMToast?

    @discardableResult
    mutating func present(_ message: String, systemImage: String, tone: DMTone,
                          actionLabel: String? = nil, id: UUID = UUID()) -> DMToast {
        let toast = DMToast(id: id, message: message, systemImage: systemImage, tone: tone, actionLabel: actionLabel)
        current = toast
        return toast
    }

    /// Dismisses only when `id` is still on screen; returns whether anything was dismissed.
    @discardableResult
    mutating func dismiss(id: UUID) -> Bool {
        guard current?.id == id else { return false }
        current = nil
        return true
    }
}

extension GameLibraryEntry {
    /// True when the entry points to a real Windows executable present on disk.
    var isExecutableInstalled: Bool {
        let trimmed = exePath.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && FileManager.default.fileExists(atPath: trimmed)
    }

    /// True when the entry is an owned Steam title not yet downloaded on disk.
    var canInstallViaSteam: Bool {
        !isExecutableInstalled && (steamAppID.map(SteamLibraryLocator.isAppID) ?? false)
    }

    var primaryActionTitle: String {
        if isExecutableInstalled { return "Play" }
        if canInstallViaSteam { return "Install" }
        return "Locate"
    }

    var primaryActionSystemImage: String {
        if isExecutableInstalled { return "play.fill" }
        if canInstallViaSteam { return "arrow.down.circle.fill" }
        return "folder"
    }
}

// MARK: - Quiet sync helpers (pure)

/// At most one quiet sync per `minInterval` seconds, so rapid ⌘-Tabbing never hammers the disk.
struct QuietSyncThrottle {
    var minInterval: TimeInterval = 8
    private(set) var lastRun: Date?

    mutating func shouldRun(now: Date = Date()) -> Bool {
        if let last = lastRun, now.timeIntervalSince(last) < minInterval { return false }
        lastRun = now
        return true
    }

    mutating func markRan(now: Date = Date()) {
        lastRun = now
    }
}

enum LibrarySyncMerge {
    /// Three-way merge of a background scan into the live library.
    /// - `snapshot`: library when the scan started · `current`: library now · `scanned`: scan result.
    /// Edits made while the scan ran win over the scan; games removed meanwhile stay removed; games added
    /// meanwhile are kept. `added` lists games the scan discovered that were not in `snapshot`.
    static func merge(snapshot: [GameLibraryEntry], current: [GameLibraryEntry],
                      scanned: [GameLibraryEntry]) -> (merged: [GameLibraryEntry], added: [GameLibraryEntry]) {
        let snap = Dictionary(snapshot.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let cur = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var merged: [GameLibraryEntry] = []
        var added: [GameLibraryEntry] = []
        var seen = Set<String>()
        for s in scanned where seen.insert(s.id).inserted {
            if let c = cur[s.id] {
                if let before = snap[s.id], before != c {
                    merged.append(c)  // edited during the scan
                } else {
                    merged.append(s)
                }
            } else if snap[s.id] != nil {
                continue  // removed during the scan
            } else {
                merged.append(s)
                added.append(s)
            }
        }
        for c in current where !seen.contains(c.id) && snap[c.id] == nil {
            merged.append(c)  // added (e.g. dropped .exe) during the scan
            seen.insert(c.id)
        }
        // Games that were in the library but missing from the scan (should not happen) are preserved.
        for c in current where !seen.contains(c.id) {
            merged.append(c)
        }
        return (merged, added)
    }

    /// "Added Hades from Steam" · "Added 2 new games from Steam" · "Added 3 new games".
    static func toastMessage(added: [GameLibraryEntry]) -> String {
        guard !added.isEmpty else { return "Library up to date" }
        let stores = Set(added.map { StorefrontKind(storeSource: $0.storeSource) })
        let from: String = {
            guard stores.count == 1, let only = stores.first, let kind = only else { return "" }
            return " from \(kind.displayName)"
        }()
        if added.count == 1 { return "Added \(added[0].title)\(from)" }
        return "Added \(added.count) new games\(from)"
    }
}

enum LaunchRecovery {
    /// A launch failed when it threw, or the game exited with a non-zero code.
    static func isFailure(exitCode: Int32?, failure: String?) -> Bool {
        if let failure, !failure.isEmpty { return true }
        if let exitCode { return exitCode != 0 }
        return false
    }
}

// MARK: - View model: toasts, recovery, live sync

extension DirectMetalViewModel {
    var toast: DMToast? { toastCenter.current }

    /// Floating glass toast for a user action; replaces any visible toast and auto-dismisses cleanly.
    func showToast(_ message: String, systemImage: String = "checkmark.circle.fill", tone: DMTone = .success,
                   actionLabel: String? = nil, onAction: (() -> Void)? = nil) {
        let shown = toastCenter.present(message, systemImage: systemImage, tone: tone, actionLabel: actionLabel)
        toastAction = onAction
        let duration = (tone == .warning || tone == .danger || actionLabel != nil)
            ? DMToastCenter.extendedDismissSeconds
            : DMToastCenter.autoDismissSeconds
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            self?.dismissToast(id: shown.id)
        }
    }

    func dismissToast(id: UUID) {
        if toastCenter.dismiss(id: id) {
            toastAction = nil
        }
    }

    func triggerToastAction() {
        let action = toastAction
        if let id = toastCenter.current?.id {
            dismissToast(id: id)
        }
        action?()
    }

    /// Opens a game's detail page and surfaces Crash Triage for immediate inspection.
    func openGameDetailsAndTriage(_ gameID: String) {
        selectedID = gameID
        showStorefrontsView = false
        showGalleryView = false
        openLogTriage()
    }

    /// Opens the Windows Steam client inside its DirectMetal prefix with `steam://install/<appID>`
    /// so owned catalog titles that aren't downloaded yet install in one click.
    func installSteamGame(_ entry: GameLibraryEntry, appID: String) {
        guard installingGameID == nil else {
            showToast("Opening Steam — please wait…", systemImage: "arrow.down.circle", tone: .neutral)
            return
        }
        guard let paths = runtimePaths else {
            showToast("Install the DirectMetal runtime first", systemImage: "exclamationmark.triangle.fill", tone: .warning)
            return
        }
        let status = storefrontStatuses[.steam] ?? StorefrontConnectionManager.detect(.steam, library: library)
        guard let exe = status.clientExecutable, let prefix = status.prefixName else {
            showStorefrontsView = true
            showToast("Connect Steam first to install \(entry.title)",
                      systemImage: "exclamationmark.triangle.fill", tone: .warning)
            return
        }

        installingGameID = entry.id
        launchStatusText = "Opening Steam to install \(entry.title)…"
        statusMessage = "Opening Steam to install \(entry.title)…"
        showToast("Opening Steam to install \(entry.title)…", systemImage: "arrow.down.circle.fill", tone: .accent)

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                _ = try StorefrontConnectionManager.launchClient(
                    .steam,
                    clientExe: exe,
                    prefixName: prefix,
                    paths: paths,
                    extraArgs: ["steam://install/\(appID)"]
                )
                DispatchQueue.main.async {
                    self.installingGameID = nil
                    self.launchStatusText = ""
                    self.statusMessage = "Sent install request for \(entry.title) to Steam."
                    self.showToast("Steam install opened for \(entry.title)",
                                   systemImage: "arrow.down.circle.fill", tone: .success)
                    self.quietSyncLibrary(force: true)
                }
            } catch {
                DispatchQueue.main.async {
                    self.installingGameID = nil
                    self.launchStatusText = ""
                    self.statusMessage = "Could not open Steam for \(entry.title): \(error.localizedDescription)"
                    self.showToast("Couldn’t open Steam for \(entry.title)",
                                   systemImage: "exclamationmark.triangle.fill", tone: .danger)
                }
            }
        }
    }

    /// Most recent launch of `gameID` when it failed and the user has not dismissed its Recovery Card.
    func failedLaunch(for gameID: String) -> LaunchDiagnostics? {
        guard runningGameID != gameID, !dismissedRecoveryIDs.contains(gameID),
              let d = lastLaunches[gameID], LaunchRecovery.isFailure(exitCode: d.exitCode, failure: d.failure)
        else { return nil }
        return d
    }

    func dismissRecovery(for gameID: String) {
        dismissedRecoveryIDs.insert(gameID)
    }

    /// Recovery Card action: apply the Balanced preset and relaunch cleanly.
    func retryInSafeMode(_ entry: GameLibraryEntry) {
        applySimplePreset(.balanced, for: entry, announce: false)
        showToast("Retrying \(entry.title) in Balanced mode", systemImage: "arrow.counterclockwise.circle.fill",
                  tone: .accent)
        play(entry)
    }

    // MARK: Live auto-sync

    /// Re-activation sync (⌘-Tab back from Steam / Epic / GOG) plus open-store manifest polling.
    func startLiveLibrarySync() {
        guard lifecycleObservers.isEmpty else { return }
        let token = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.quietSyncLibrary() }
        }
        lifecycleObservers.append(token)
    }

    /// Silent background sync: no spinner and no status change unless new games actually arrive, in which case
    /// they spring into the shelf and a toast says where they came from. Throttled to once per 8 s.
    func quietSyncLibrary(force: Bool = false) {
        guard !isScanning, !quietSyncInFlight, runningGameID == nil else { return }
        if force {
            quietSyncThrottle.markRan()
        } else if !quietSyncThrottle.shouldRun() {
            return
        }
        quietSyncInFlight = true
        let snapshot = library
        DispatchQueue.global(qos: .utility).async {
            let scanned = GameLibraryManager().scanKnownLocations()
            let fingerprint = GameLibraryManager().storeManifestFingerprint()
            DispatchQueue.main.async {
                self.quietSyncInFlight = false
                self.lastStoreFingerprint = fingerprint
                self.applyQuietSync(snapshot: snapshot, scanned: scanned)
            }
        }
    }

    private func applyQuietSync(snapshot: [GameLibraryEntry], scanned: [GameLibraryEntry]) {
        // A full (visible) scan that started meanwhile owns the result.
        guard !isScanning else { return }
        let outcome = LibrarySyncMerge.merge(snapshot: snapshot, current: library, scanned: scanned)
        if outcome.merged != scanned { libraryManager.save(outcome.merged) }
        guard !outcome.added.isEmpty else {
            if outcome.merged != library { library = outcome.merged }
            return
        }
        GameArtworkManager.shared.invalidate()
        DMMotion.perform(DMMotion.gentle) { library = outcome.merged }
        if selectedID == nil { selectedID = outcome.added.first?.id }
        let message = LibrarySyncMerge.toastMessage(added: outcome.added)
        statusMessage = "\(message) (\(library.count) total)."
        showToast(message, systemImage: "sparkles", tone: .success)
        refreshStorefronts()
    }

    /// While a store client is open, check its manifests every 15 s and quietly sync when they change.
    func updateStorefrontManifestPolling() {
        storefrontPollTimer?.invalidate()
        storefrontPollTimer = nil
        guard activeStorefrontTask != nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollStorefrontManifests() }
        }
        timer.tolerance = 3
        storefrontPollTimer = timer
    }

    private func pollStorefrontManifests() {
        guard activeStorefrontTask != nil, !isScanning, !quietSyncInFlight else { return }
        DispatchQueue.global(qos: .utility).async {
            let fingerprint = GameLibraryManager().storeManifestFingerprint()
            DispatchQueue.main.async {
                let previous = self.lastStoreFingerprint
                self.lastStoreFingerprint = fingerprint
                if let previous, previous != fingerprint {
                    self.quietSyncLibrary(force: true)
                }
            }
        }
    }

    // MARK: Storefront Connections & Consumer Presets

    func refreshStorefronts() {
        let snapshot = library
        DispatchQueue.global(qos: .userInitiated).async {
            let detected = StorefrontConnectionManager.detectAll(library: snapshot)
            DispatchQueue.main.async {
                self.storefrontStatuses = detected
            }
        }
    }

    func openStorefrontsHub() {
        showStorefrontsView = true
    }

    func selectLibraryHome() {
        showStorefrontsView = false
        showGalleryView = true
        activeStoreFilter = nil
        activeCollectionID = nil
        libraryFilter = .all
    }

    func selectFavoritesView() {
        showStorefrontsView = false
        showGalleryView = true
        activeStoreFilter = nil
        activeCollectionID = nil
        libraryFilter = .favorites
    }

    func selectStorefrontFilter(_ kind: StorefrontKind) {
        let status = storefrontStatuses[kind]
        if status?.isConnected == true || storeGameCount(kind) > 0 {
            showStorefrontsView = false
            showGalleryView = true
            activeCollectionID = nil
            libraryFilter = .all
            activeStoreFilter = kind
        } else {
            showStorefrontsView = true
        }
    }

    func connectStorefront(_ kind: StorefrontKind) {
        if let busy = activeStorefrontTask {
            showToast("\(busy.displayName) is already busy", systemImage: "hourglass", tone: .neutral)
            return
        }
        guard let paths = runtimePaths else {
            storefrontTaskError = StorefrontConnectionError.runtimeMissing.localizedDescription
            statusMessage = "Install the runtime first to connect \(kind.displayName)."
            showToast("Install the DirectMetal runtime first", systemImage: "exclamationmark.triangle.fill", tone: .warning)
            return
        }
        // If already installed in a managed prefix, launch it directly for login/downloads!
        if let st = storefrontStatuses[kind], st.canOpenClient {
            openStorefront(kind)
            return
        }
        activeStorefrontTask = kind
        storefrontTaskPhase = "Preparing \(kind.displayName)…"
        storefrontTaskFraction = 0.05
        storefrontTaskError = nil
        statusMessage = "Connecting \(kind.displayName)…"

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let exe = try StorefrontConnectionManager.downloadAndInstall(kind, paths: paths) { phase, frac in
                    DispatchQueue.main.async {
                        self.storefrontTaskPhase = phase
                        self.storefrontTaskFraction = frac
                        self.statusMessage = phase
                    }
                }
                DispatchQueue.main.async {
                    self.storefrontTaskPhase = "Opening \(kind.displayName) — sign in to install games…"
                    self.storefrontTaskFraction = 1.0
                    self.refreshStorefronts()
                    self.refreshPrefixes()
                    self.showToast("\(kind.displayName) connected — sign in to install games",
                                   systemImage: "link.circle.fill", tone: .success)
                }
                _ = try? StorefrontConnectionManager.launchClient(
                    kind,
                    clientExe: exe,
                    prefixName: kind.managedPrefixName,
                    paths: paths
                )
                DispatchQueue.main.async {
                    self.activeStorefrontTask = nil
                    self.storefrontTaskPhase = ""
                    self.storefrontTaskFraction = -1
                    self.statusMessage = "\(kind.displayName) connected. Syncing games…"
                    self.scanLibrary()
                }
            } catch {
                DispatchQueue.main.async {
                    self.activeStorefrontTask = nil
                    self.storefrontTaskPhase = ""
                    self.storefrontTaskFraction = -1
                    self.storefrontTaskError = error.localizedDescription
                    self.statusMessage = "Could not connect \(kind.displayName): \(error.localizedDescription)"
                    self.showToast("Couldn’t connect \(kind.displayName)", systemImage: "exclamationmark.triangle.fill",
                                   tone: .warning)
                }
            }
        }
    }

    func openStorefront(_ kind: StorefrontKind) {
        if let busy = activeStorefrontTask {
            showToast("\(busy.displayName) is already open", systemImage: "arrow.up.forward.app", tone: .neutral)
            return
        }
        guard let paths = runtimePaths else {
            statusMessage = "Install the runtime first to open \(kind.displayName)."
            showToast("Install the DirectMetal runtime first", systemImage: "exclamationmark.triangle.fill", tone: .warning)
            return
        }
        guard let st = storefrontStatuses[kind], let exe = st.clientExecutable, let prefix = st.prefixName else {
            connectStorefront(kind)
            return
        }
        activeStorefrontTask = kind
        storefrontTaskPhase = "\(kind.displayName) is open — new games appear here automatically"
        storefrontTaskFraction = -1
        storefrontTaskError = nil
        statusMessage = "Opening \(kind.displayName)…"
        showToast("Opening \(kind.displayName)…", systemImage: "arrow.up.forward.app", tone: .accent)

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                _ = try StorefrontConnectionManager.launchClient(kind, clientExe: exe, prefixName: prefix, paths: paths)
                DispatchQueue.main.async {
                    self.activeStorefrontTask = nil
                    self.storefrontTaskPhase = ""
                    self.statusMessage = "Syncing \(kind.displayName) library…"
                    self.scanLibrary()
                }
            } catch {
                DispatchQueue.main.async {
                    self.activeStorefrontTask = nil
                    self.storefrontTaskPhase = ""
                    self.storefrontTaskError = error.localizedDescription
                    self.statusMessage = "Could not open \(kind.displayName): \(error.localizedDescription)"
                    self.showToast("Couldn’t open \(kind.displayName)",
                                   systemImage: "exclamationmark.triangle.fill", tone: .danger)
                }
            }
        }
    }

    func applySimplePreset(_ preset: SimpleQualityPreset, for entry: GameLibraryEntry, announce: Bool = true) {
        update(entry.id) { e in
            switch preset {
            case .auto:
                e.perfProfile = .balanced
                e.upscaleMode = "off"
                e.retinaMode = true
            case .balanced:
                e.perfProfile = .balanced
                e.upscaleMode = "quality"
                e.retinaMode = true
            case .performance:
                e.perfProfile = .ultra
                e.upscaleMode = "performance"
                e.retinaMode = true
            }
        }
        statusMessage = "Set \(entry.title) to \(preset.rawValue) preset."
        if announce {
            showToast("\(preset.rawValue) preset applied", systemImage: "slider.horizontal.3", tone: .accent)
        }
    }
}

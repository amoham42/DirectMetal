import AppKit
import Foundation

// First-class PC storefront connection, installation, detection and launch manager.
// Lets macOS gamers connect Steam, Epic Games, GOG Galaxy, Battle.net and Ubisoft Connect
// in one click without hunting for .exe files or managing Wine prefixes manually.

enum StorefrontKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case steam
    case epic
    case gog
    case battlenet
    case ubisoft

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .steam: return "Steam"
        case .epic: return "Epic Games"
        case .gog: return "GOG Galaxy"
        case .battlenet: return "Battle.net"
        case .ubisoft: return "Ubisoft Connect"
        }
    }

    var shortName: String {
        switch self {
        case .steam: return "Steam"
        case .epic: return "Epic"
        case .gog: return "GOG"
        case .battlenet: return "Battle.net"
        case .ubisoft: return "Ubisoft"
        }
    }

    var tagline: String {
        switch self {
        case .steam:
            return "Sign in to Steam to download and play your Windows Steam library directly."
        case .epic:
            return "Connect Epic Games Store or auto-sync games installed with Heroic."
        case .gog:
            return "Sign in to GOG Galaxy for DRM-free Windows games and cloud saves."
        case .battlenet:
            return "Connect Battle.net to install and launch Blizzard Windows titles."
        case .ubisoft:
            return "Connect Ubisoft Connect to download and launch Ubisoft PC games."
        }
    }

    var symbolName: String {
        switch self {
        case .steam: return "gamecontroller.fill"
        case .epic: return "bolt.shield.fill"
        case .gog: return "sparkles"
        case .battlenet: return "flame.fill"
        case .ubisoft: return "shield.lefthalf.filled"
        }
    }

    /// Primary storefronts highlighted directly in the sidebar.
    var isPrimary: Bool {
        switch self {
        case .steam, .epic, .gog: return true
        case .battlenet, .ubisoft: return false
        }
    }

    /// Key stored on `GameLibraryEntry.storeSource`.
    var storeSourceKey: String { rawValue }

    /// Dedicated APFS CoW prefix managed by DirectMetal for this storefront.
    var managedPrefixName: String { rawValue }

    /// Official HTTPS vendor installer URL.
    var installerURL: URL {
        switch self {
        case .steam:
            return URL(string: "https://cdn.akamai.steamstatic.com/client/installer/SteamSetup.exe")!
        case .epic:
            return URL(string: "https://launcher-public-service-prod06.ol.epicgames.com/launcher/api/installer/download/EpicGamesLauncherInstaller.msi")!
        case .gog:
            return URL(string: "https://webinstallers.gog-statics.com/download/GOG_Galaxy_2.0.exe")!
        case .battlenet:
            return URL(string: "https://downloader.battle.net/download/getInstaller?os=win&installer=Battle.net-Setup.exe")!
        case .ubisoft:
            return URL(string: "https://static3.cdn.ubi.com/orbit/launcher_installer/UbisoftConnectInstaller.exe")!
        }
    }

    var installerFileName: String {
        switch self {
        case .steam: return "SteamSetup.exe"
        case .epic: return "EpicGamesLauncherInstaller.msi"
        case .gog: return "GOG_Galaxy_2.0.exe"
        case .battlenet: return "Battle.net-Setup.exe"
        case .ubisoft: return "UbisoftConnectInstaller.exe"
        }
    }

    var isMSIInstaller: Bool {
        installerFileName.lowercased().hasSuffix(".msi")
    }

    /// Silent/unattended arguments when installing the Windows storefront client.
    var silentInstallArguments: [String] {
        switch self {
        case .steam: return ["/S"]
        case .epic: return [] // handled via msiexec /i <path> /qn
        case .gog: return ["/VERYSILENT", "/NORESTART"]
        case .battlenet: return [] // Battle.net presents its own login & install window
        case .ubisoft: return ["/S"]
        }
    }

    /// Recommended flags when opening the storefront UI under Wine on Apple Silicon.
    var clientLaunchArguments: [String] {
        switch self {
        case .steam: return ["-nofriendsui", "-no-cef-sandbox"]
        case .epic: return ["-opengl", "-SkipBuildPatchPrereq"]
        case .gog: return []
        case .battlenet: return []
        case .ubisoft: return []
        }
    }

    /// Relative paths inside a Wine prefix where the storefront executable is installed.
    var relativeClientExecutablePaths: [String] {
        switch self {
        case .steam:
            return [
                "drive_c/Program Files (x86)/Steam/steam.exe",
                "drive_c/Program Files/Steam/steam.exe",
            ]
        case .epic:
            return [
                "drive_c/Program Files (x86)/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe",
                "drive_c/Program Files (x86)/Epic Games/Launcher/Portal/Binaries/Win32/EpicGamesLauncher.exe",
                "drive_c/Program Files/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe",
            ]
        case .gog:
            return [
                "drive_c/Program Files (x86)/GOG Galaxy/GalaxyClient.exe",
                "drive_c/Program Files/GOG Galaxy/GalaxyClient.exe",
            ]
        case .battlenet:
            return [
                "drive_c/Program Files (x86)/Battle.net/Battle.net Launcher.exe",
                "drive_c/Program Files (x86)/Battle.net/Battle.net.exe",
            ]
        case .ubisoft:
            return [
                "drive_c/Program Files (x86)/Ubisoft/Ubisoft Game Launcher/UbisoftConnect.exe",
                "drive_c/Program Files (x86)/Ubisoft/Ubisoft Game Launcher/upc.exe",
            ]
        }
    }

    /// Allowed vendor hosts for installer downloads (blocks arbitrary HTTP or untrusted redirects).
    static let allowedInstallerHosts: Set<String> = [
        "cdn.akamai.steamstatic.com",
        "launcher-public-service-prod06.ol.epicgames.com",
        "webinstallers.gog-statics.com",
        "downloader.battle.net",
        "static3.cdn.ubi.com",
    ]
}

enum StorefrontInstallSource: Equatable, Sendable {
    case notConnected
    case directMetalPrefix(String)
    case heroicLinked
    case externalPrefix(String)

    var label: String {
        switch self {
        case .notConnected: return "Not connected"
        case .directMetalPrefix: return "Connected"
        case .heroicLinked: return "Synced via Heroic"
        case .externalPrefix(let source): return "Detected in \(source)"
        }
    }
}

struct StorefrontStatus: Identifiable, Equatable, Sendable {
    let kind: StorefrontKind
    let clientExecutable: URL?
    let prefixName: String?
    let installSource: StorefrontInstallSource
    let gameCount: Int

    var id: StorefrontKind { kind }

    var isConnected: Bool {
        installSource != .notConnected || gameCount > 0
    }

    var canOpenClient: Bool {
        clientExecutable != nil && prefixName != nil
    }
}

enum StorefrontConnectionError: LocalizedError {
    case runtimeMissing
    case untrustedInstallerURL(String)
    case downloadFailed(String)
    case installerFailed(Int32)
    case clientNotFoundAfterInstall(String)

    var errorDescription: String? {
        switch self {
        case .runtimeMissing:
            return "Install the DirectMetal runtime first so Windows storefronts can run."
        case .untrustedInstallerURL(let host):
            return "Blocked storefront installer from untrusted host: \(host)"
        case .downloadFailed(let detail):
            return "Could not download storefront installer: \(detail)"
        case .installerFailed(let code):
            return "Storefront installer exited with status \(code)."
        case .clientNotFoundAfterInstall(let name):
            return "\(name) finished setup, but its launcher was not found in the prefix yet."
        }
    }
}

/// Consumer-friendly one-click quality preset that tunes technical settings behind the scenes.
enum SimpleQualityPreset: String, CaseIterable, Identifiable, Sendable {
    case auto = "Auto"
    case balanced = "Balanced"
    case performance = "Max Performance"

    var id: String { rawValue }

    var caption: String {
        switch self {
        case .auto: return "Best settings for your Mac"
        case .balanced: return "Crisp visuals, cooler & quieter"
        case .performance: return "Highest frame rate with MetalFX"
        }
    }

    /// Infers the active preset from a game entry's underlying technical flags.
    static func infer(from entry: GameLibraryEntry) -> SimpleQualityPreset {
        let up = entry.upscaleMode.lowercased()
        if entry.perfProfile == .ultra && up == "performance" {
            return .performance
        }
        if entry.perfProfile == .balanced && up == "quality" {
            return .balanced
        }
        return .auto
    }
}

// MARK: - Wedged Storefront Recovery (pure, unit-tested)

enum StorefrontRecovery {
    /// Minimum uptime before a `steam.exe` with no `steamwebhelper.exe` is treated as wedged (avoids killing
    /// a freshly-booting Steam instance whose CEF helper hasn't spawned yet).
    static let wedgedSteamMinUptimeSeconds = 20

    static func isSteamWedged(steamUptimeSeconds: Int, hasWebHelper: Bool) -> Bool {
        !hasWebHelper && steamUptimeSeconds >= wedgedSteamMinUptimeSeconds
    }

    /// Parses `ps -o etime=` strings (`MM:SS`, `HH:MM:SS`, or `D-HH:MM:SS`) into total seconds.
    static func parseElapsedSeconds(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var days = 0
        var timePart = trimmed
        if let dash = trimmed.firstIndex(of: "-") {
            guard let d = Int(trimmed[..<dash]), d >= 0 else { return nil }
            days = d
            timePart = String(trimmed[trimmed.index(after: dash)...])
        }
        let comps = timePart.split(separator: ":").compactMap { Int($0) }
        switch comps.count {
        case 2:
            return days * 86_400 + comps[0] * 60 + comps[1]
        case 3:
            return days * 86_400 + comps[0] * 3_600 + comps[1] * 60 + comps[2]
        default:
            return nil
        }
    }
}

enum StorefrontConnectionManager {
    /// Validates that a storefront installer URL is HTTPS and on the official vendor host allowlist.
    static func isAllowedInstallerURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              StorefrontKind.allowedInstallerHosts.contains(host) else {
            return false
        }
        return true
    }

    static func installerCacheDirectory() -> URL {
        let caches = StoreMetadataLocator.homeDirectory()
            .appendingPathComponent("Library/Caches/DirectMetal/StorefrontInstallers", isDirectory: true)
        return caches
    }

    static func prefixesRoot() -> URL {
        StoreMetadataLocator.homeDirectory()
            .appendingPathComponent("Library/Application Support/DirectMetal/Prefixes", isDirectory: true)
    }

    /// Checks DirectMetal prefixes, Heroic configs, and external Mac gaming bottles to determine
    /// live connection state for every supported storefront. Pure filesystem read; safe off-main.
    static func detectAll(library: [GameLibraryEntry]) -> [StorefrontKind: StorefrontStatus] {
        var out: [StorefrontKind: StorefrontStatus] = [:]
        for kind in StorefrontKind.allCases {
            out[kind] = detect(kind, library: library)
        }
        return out
    }

    static func detect(_ kind: StorefrontKind, library: [GameLibraryEntry]) -> StorefrontStatus {
        let fm = FileManager.default
        let count = library.reduce(0) { acc, entry in
            acc + (entry.storeSource?.lowercased() == kind.storeSourceKey ? 1 : 0)
        }

        // 1. Check DirectMetal's managed prefix first, then any other DirectMetal prefix.
        let pRoot = prefixesRoot()
        let managedDir = pRoot.appendingPathComponent(kind.managedPrefixName, isDirectory: true)
        if let exe = findClientExecutable(for: kind, inPrefix: managedDir, fm: fm) {
            return StorefrontStatus(
                kind: kind,
                clientExecutable: exe,
                prefixName: kind.managedPrefixName,
                installSource: .directMetalPrefix(kind.managedPrefixName),
                gameCount: count
            )
        }

        if let prefixNames = try? fm.contentsOfDirectory(atPath: pRoot.path).sorted() {
            for name in prefixNames where name != kind.managedPrefixName {
                let dir = pRoot.appendingPathComponent(name, isDirectory: true)
                if let exe = findClientExecutable(for: kind, inPrefix: dir, fm: fm) {
                    return StorefrontStatus(
                        kind: kind,
                        clientExecutable: exe,
                        prefixName: name,
                        installSource: .directMetalPrefix(name),
                        gameCount: count
                    )
                }
            }
        }

        // 2. Check Heroic Games Launcher for Epic / GOG users already synced on this Mac.
        if kind == .epic || kind == .gog {
            let heroic = StoreMetadataLocator.heroicRoot()
            let marker = kind == .epic
                ? heroic.appendingPathComponent("legendaryConfig/legendary/installed.json")
                : heroic.appendingPathComponent("gog_store/installed.json")
            if fm.fileExists(atPath: marker.path) {
                return StorefrontStatus(
                    kind: kind,
                    clientExecutable: nil,
                    prefixName: nil,
                    installSource: .heroicLinked,
                    gameCount: count
                )
            }
        }

        // 3. Check external bottles (Whisky / CrossOver) for read-only discovery awareness.
        let home = StoreMetadataLocator.homeDirectory()
        let externalRoots: [(label: String, root: URL)] = [
            ("Whisky", home.appendingPathComponent("Library/Containers/com.isaacmarovitz.Whisky/Bottles", isDirectory: true)),
            ("CrossOver", home.appendingPathComponent("Library/Application Support/CrossOver/Bottles", isDirectory: true)),
        ]
        for ext in externalRoots {
            guard let bottles = try? fm.contentsOfDirectory(atPath: ext.root.path).sorted() else { continue }
            for bottle in bottles {
                let dir = ext.root.appendingPathComponent(bottle, isDirectory: true)
                if let exe = findClientExecutable(for: kind, inPrefix: dir, fm: fm) {
                    return StorefrontStatus(
                        kind: kind,
                        clientExecutable: exe,
                        prefixName: nil,
                        installSource: .externalPrefix(ext.label),
                        gameCount: count
                    )
                }
            }
        }

        return StorefrontStatus(
            kind: kind,
            clientExecutable: nil,
            prefixName: nil,
            installSource: .notConnected,
            gameCount: count
        )
    }

    static func findClientExecutable(for kind: StorefrontKind, inPrefix prefixDir: URL, fm: FileManager = .default) -> URL? {
        for rel in kind.relativeClientExecutablePaths {
            let candidate = prefixDir.appendingPathComponent(rel)
            if fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    /// Downloads the official storefront installer (cached cleanly on disk), installs it into its
    /// managed APFS prefix, and opens the storefront client so the user can sign in and install games.
    static func downloadAndInstall(
        _ kind: StorefrontKind,
        paths: RuntimePaths,
        onProgress: @escaping @Sendable (String, Double) -> Void
    ) throws -> URL {
        let url = kind.installerURL
        guard isAllowedInstallerURL(url) else {
            throw StorefrontConnectionError.untrustedInstallerURL(url.host ?? url.absoluteString)
        }

        let fm = FileManager.default
        let cacheDir = installerCacheDirectory()
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let dest = cacheDir.appendingPathComponent(kind.installerFileName)

        if !fm.fileExists(atPath: dest.path) {
            onProgress("Downloading \(kind.displayName)…", 0.15)
            try downloadFile(from: url, to: dest)
        }

        onProgress("Installing \(kind.displayName)…", 0.55)
        let prefixName = kind.managedPrefixName
        let prefixDir = prefixesRoot().appendingPathComponent(prefixName, isDirectory: true)

        if kind.isMSIInstaller {
            let msiexec = prefixDir.appendingPathComponent("drive_c/windows/system32/msiexec.exe")
            // Ensure prefix exists via APFS CoW before invoking msiexec.
            if !fm.fileExists(atPath: msiexec.path),
               let base = (try? RuntimeLauncher.ensureBasePrefix(paths: paths)) ?? paths.arm64ecBasePrefix ?? paths.basePrefix {
                _ = try? PrefixManager(prefixRoot: prefixesRoot()).createOrEnsure(
                    name: prefixName,
                    basePrefix: base,
                    gameExe: dest.path,
                    dxApi: "storefront"
                )
            }
            let zPath = "Z:" + dest.path.replacingOccurrences(of: "/", with: "\\")
            let targetExe = fm.fileExists(atPath: msiexec.path) ? msiexec.path : dest.path
            let args = fm.fileExists(atPath: msiexec.path) ? ["/i", zPath, "/qn"] : []
            let res = try RuntimeLauncher.runExecutable(
                exePath: targetExe,
                prefixName: prefixName,
                extraArgs: args,
                enableHUD: false,
                engine: .auto,
                virtualDesktop: "off"
            )
            if res.exitCode != 0 && findClientExecutable(for: kind, inPrefix: prefixDir, fm: fm) == nil {
                throw StorefrontConnectionError.installerFailed(res.exitCode)
            }
        } else {
            let res = try RuntimeLauncher.runExecutable(
                exePath: dest.path,
                prefixName: prefixName,
                extraArgs: kind.silentInstallArguments,
                enableHUD: false,
                engine: .auto,
                virtualDesktop: "off"
            )
            if res.exitCode != 0 && findClientExecutable(for: kind, inPrefix: prefixDir, fm: fm) == nil {
                throw StorefrontConnectionError.installerFailed(res.exitCode)
            }
        }

        guard let clientExe = findClientExecutable(for: kind, inPrefix: prefixDir, fm: fm) else {
            throw StorefrontConnectionError.clientNotFoundAfterInstall(kind.displayName)
        }
        onProgress("Opening \(kind.displayName)…", 0.9)
        return clientExe
    }

    /// Launches an already-installed storefront client inside its managed DirectMetal prefix.
    @discardableResult
    static func launchClient(
        _ kind: StorefrontKind,
        clientExe: URL,
        prefixName: String,
        paths: RuntimePaths,
        extraArgs: [String] = []
    ) throws -> Int32 {
        let prefixURL = PrefixManager().prefixURL(named: prefixName)
        var launchArgs = kind.clientLaunchArguments + extraArgs
        if kind == .steam {
            recoverWedgedSteamIfNeeded(prefixURL: prefixURL, paths: paths)
            if extraArgs.isEmpty {
                launchArgs.append("steam://open/main")
            }
        }
        scheduleWineWindowActivation()
        let res = try RuntimeLauncher.runExecutable(
            exePath: clientExe.path,
            prefixName: prefixName,
            extraArgs: launchArgs,
            enableHUD: false,
            engine: .auto,
            virtualDesktop: "off"
        )
        activateWineWindows()
        return res.exitCode
    }

    /// Detects an orphaned `steam.exe` whose CEF webhelper (`steamwebhelper.exe`) crashed/exited,
    /// leaving Steam running headless with zero UI windows, and resets that prefix's wineserver cleanly
    /// so the new launch opens a fresh visible Steam window.
    private static func recoverWedgedSteamIfNeeded(prefixURL: URL, paths: RuntimePaths) {
        let state = inspectRunningSteamProcesses()
        guard let oldestAge = state.oldestSteamSeconds,
              StorefrontRecovery.isSteamWedged(steamUptimeSeconds: oldestAge, hasWebHelper: state.hasWebHelper)
        else { return }

        guard let ws = paths.arm64ecWineserverBin ?? paths.wineserverBin else { return }
        let proc = Process()
        proc.executableURL = ws
        proc.arguments = ["-k"]
        var env = ProcessInfo.processInfo.environment
        env["WINEPREFIX"] = prefixURL.path
        proc.environment = env
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try? proc.run()
        proc.waitUntilExit()
        Thread.sleep(forTimeInterval: 0.8)
    }

    private static func inspectRunningSteamProcesses() -> (oldestSteamSeconds: Int?, hasWebHelper: Bool) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-axo", "etime=,command="]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        do {
            try proc.run()
        } catch {
            return (nil, false)
        }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        var oldestSteam: Int?
        var hasWebHelper = false
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let splitIdx = line.firstIndex(where: \.isWhitespace) else { continue }
            let etime = String(line[..<splitIdx])
            let cmd = String(line[splitIdx...]).lowercased()
            if cmd.contains("steamwebhelper.exe") {
                hasWebHelper = true
            } else if cmd.contains("steam.exe") {
                if let secs = StorefrontRecovery.parseElapsedSeconds(etime) {
                    oldestSteam = max(oldestSteam ?? 0, secs)
                }
            }
        }
        return (oldestSteam, hasWebHelper)
    }

    private static func scheduleWineWindowActivation() {
        for delay in [1.5, 4.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                activateWineWindows()
            }
        }
    }

    static func activateWineWindows() {
        DispatchQueue.main.async {
            for app in NSWorkspace.shared.runningApplications {
                let name = (app.localizedName ?? "").lowercased()
                let exe = (app.executableURL?.lastPathComponent ?? "").lowercased()
                if name.contains("wine") || name.contains("steam") || exe.contains("wine") {
                    app.unhide()
                    app.activate()
                }
            }
        }
    }

    /// Blocking HTTPS download via URLSession with atomic write.
    private static func downloadFile(from url: URL, to dest: URL) throws {
        let sem = DispatchSemaphore(value: 0)
        var downloadedURL: URL?
        var responseError: Error?
        var httpCode: Int = 0

        let task = URLSession.shared.downloadTask(with: url) { tmp, resp, err in
            defer { sem.signal() }
            if let err {
                responseError = err
                return
            }
            if let http = resp as? HTTPURLResponse {
                httpCode = http.statusCode
            }
            if let tmp {
                let staging = dest.appendingPathExtension("download")
                try? FileManager.default.removeItem(at: staging)
                do {
                    try FileManager.default.copyItem(at: tmp, to: staging)
                    downloadedURL = staging
                } catch {
                    responseError = error
                }
            }
        }
        task.resume()
        sem.wait()

        if let err = responseError {
            throw StorefrontConnectionError.downloadFailed(err.localizedDescription)
        }
        guard (200..<300).contains(httpCode), let staging = downloadedURL else {
            throw StorefrontConnectionError.downloadFailed("HTTP \(httpCode)")
        }
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: staging, to: dest)
    }
}

import AppKit
import SwiftUI

// Reusable launcher building blocks: badges, pills, monograms, artwork, the hardware telemetry strip,
// sidebar rows and the status bar. Pure presentation, styled by DirectMetalTheme.swift.

// MARK: - Presentation helpers

struct LauncherBadge: Identifiable, Hashable {
    let text: String
    let color: Color
    var id: String { text }
}

enum LauncherStyle {
    static let metalFXOptions: [(tag: String, label: String)] = [
        ("off", "Off"),
        ("quality", "Quality 1.5x"),
        ("balanced", "Balanced 1.7x"),
        ("performance", "Perf 2.0x"),
        ("ultra_performance", "Ultra Perf 2.5x"),
    ]

    static let fpsCapOptions: [(cap: Int, label: String)] = [
        (0, "Uncapped"),
        (30, "30 FPS"),
        (40, "40 FPS (120 Hz 3:1)"),
        (60, "60 FPS"),
        (90, "90 FPS"),
        (120, "120 FPS (ProMotion)"),
        (144, "144 FPS"),
    ]

    /// Graphics API tags. Monochrome by design: the tag text carries the meaning, not a rainbow of tints.
    static func apiBadges(for entry: GameLibraryEntry) -> [LauncherBadge] {
        var out: [LauncherBadge] = []
        let apis = Set(entry.detectedAPIs)
        let neutral = DMColor.inkMuted
        if apis.contains("D3D12") { out.append(LauncherBadge(text: "DX12", color: neutral)) }
        if apis.contains("D3D11") { out.append(LauncherBadge(text: "DX11", color: neutral)) }
        if apis.contains("D3D10") { out.append(LauncherBadge(text: "DX10", color: neutral)) }
        if apis.contains("D3D9") { out.append(LauncherBadge(text: "DX9", color: neutral)) }
        if apis.contains("Vulkan") { out.append(LauncherBadge(text: "Vulkan", color: neutral)) }
        if apis.contains("OpenGL") { out.append(LauncherBadge(text: "OpenGL", color: neutral)) }
        if !entry.detectedUpscalers.isEmpty || entry.launchUpscaleMode != nil {
            out.append(LauncherBadge(text: "MetalFX", color: DMColor.accent))
        }
        return out
    }

    /// Stable per-title tint, kept for callers that colour-code titles. Desaturated, violet-free palette.
    static func accent(for title: String) -> Color {
        let palette: [Color] = [
            Color(red: 0.33, green: 0.45, blue: 0.58), Color(red: 0.36, green: 0.50, blue: 0.47),
            Color(red: 0.55, green: 0.47, blue: 0.36), Color(red: 0.42, green: 0.44, blue: 0.48),
            Color(red: 0.30, green: 0.48, blue: 0.55), Color(red: 0.52, green: 0.40, blue: 0.38),
            Color(red: 0.40, green: 0.50, blue: 0.38), Color(red: 0.47, green: 0.47, blue: 0.43),
        ]
        let sum = title.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fff_ffff }
        return palette[sum % palette.count]
    }

    static func initials(for title: String) -> String {
        let words = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let letters = words.prefix(2).compactMap { $0.first.map { String($0).uppercased() } }
        return letters.isEmpty ? "?" : letters.joined()
    }

    static func lastPlayedText(_ iso: String?) -> String {
        guard let iso, let date = GameLibraryManager.isoFormatter.date(from: iso) else { return "Never played" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return "Played " + f.localizedString(for: date, relativeTo: Date())
    }

    static func playtimeText(_ seconds: Double) -> String? {
        guard seconds.isFinite, seconds >= 60 else { return nil }
        let mins = Int((seconds / 60.0).rounded())
        if mins < 60 { return "\(mins)m played" }
        let hrs = seconds / 3600.0
        return String(format: "%.1f hrs played", hrs)
    }

    /// Primary graphics API tag (highest Direct3D level, else Vulkan/OpenGL), for compact rows and cards.
    static func primaryAPI(for entry: GameLibraryEntry) -> String? {
        apiBadges(for: entry).first(where: { $0.text != "MetalFX" })?.text
    }

    /// Quiet one-line metadata: storefront · architecture · playtime (or last played).
    static func compactMetadata(for entry: GameLibraryEntry, includeAPI: Bool = false) -> String {
        var parts: [String] = []
        if includeAPI, let api = primaryAPI(for: entry) { parts.append(api) }
        if let store = StorePill.info(entry.storeSource)?.label { parts.append(store) }
        if entry.architecture != "unknown" { parts.append(entry.architecture) }
        if let pt = playtimeText(entry.totalPlaySeconds) {
            parts.append(pt.replacingOccurrences(of: " played", with: ""))
        }
        return parts.joined(separator: " · ")
    }
}

/// API / feature tag. Neutral monochrome tag; MetalFX alone carries the accent.
struct BadgeView: View {
    let badge: LauncherBadge
    var body: some View {
        DMPill(text: badge.text, tone: badge.text == "MetalFX" ? .accent : .neutral)
    }
}

struct ArchPill: View {
    let architecture: String
    var body: some View {
        DMPill(text: architecture, monospaced: true)
    }
}

/// Compact storefront pill (Steam / GOG / Epic); renders nothing for standalone / unknown games.
struct StorePill: View {
    let source: String?
    var gameID: String? = nil

    static func info(_ source: String?) -> (label: String, color: Color)? {
        switch source?.lowercased() {
        case "steam": return ("Steam", Color(red: 0.20, green: 0.26, blue: 0.33))
        case "gog": return ("GOG", Color(white: 0.30))
        case "epic": return ("Epic", Color(white: 0.22))
        default: return nil
        }
    }

    var body: some View {
        if let info = StorePill.info(source) {
            DMPill(text: info.label)
                .help(gameID.map { "\(info.label) game ID \($0)" } ?? "Installed by \(info.label)")
        }
    }
}

/// Fallback cover when a game has no artwork: graphite tile with crisp initials.
struct GameMonogram: View {
    let title: String
    var size: CGFloat = 34
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            .fill(LinearGradient(colors: [Color(white: 0.34), Color(white: 0.18)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay(
                Text(LauncherStyle.initials(for: title))
                    .font(.system(size: size * 0.36, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
            )
            .overlay(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).strokeBorder(DMColor.hairline, lineWidth: 1))
    }
}

/// Compact status tile: semantic dot, label and value.
struct StatusPill: View {
    let title: String
    let value: String
    let ok: Bool
    var body: some View {
        HStack(spacing: DMSpacing.sm) {
            DMStatusDot(tone: ok ? .success : .warning, size: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(DMFont.rowCaption).foregroundStyle(DMColor.inkMuted).lineLimit(1)
                Text(value).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DMSpacing.md - 2)
        .padding(.vertical, DMSpacing.sm)
        .background(DMColor.surface, in: RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous).strokeBorder(DMColor.hairline))
    }
}

// MARK: - Artwork

/// Loads a game's artwork (cached, decoded off the main thread) and hands it to `content`.
/// `nil` means "no artwork yet / none available" so callers can draw their own fallback.
struct ArtworkImageReader<Content: View>: View {
    let entry: GameLibraryEntry
    var style: ArtworkStyle = .banner
    @ViewBuilder var content: (NSImage?) -> Content
    @State private var image: NSImage?

    init(entry: GameLibraryEntry, style: ArtworkStyle = .banner, @ViewBuilder content: @escaping (NSImage?) -> Content) {
        self.entry = entry
        self.style = style
        self.content = content
        _image = State(initialValue: GameArtworkManager.shared.cachedArtwork(for: entry, style: style))
    }

    var body: some View {
        content(image)
            .task(id: GameArtworkManager.artworkKey(entry, style)) {
                let loaded = await ArtworkLoader.load(entry, style)
                if !Task.isCancelled { image = loaded }
            }
    }
}

enum ArtworkLoader {
    @MainActor
    static func load(_ entry: GameLibraryEntry, _ style: ArtworkStyle) async -> NSImage? {
        if let cached = GameArtworkManager.shared.cachedArtwork(for: entry, style: style) { return cached }
        let box = await withCheckedContinuation { (cont: CheckedContinuation<ArtworkBox, Never>) in
            DispatchQueue.global(qos: .utility).async {
                cont.resume(returning: ArtworkBox(image: GameArtworkManager.shared.loadArtwork(for: entry, style: style)))
            }
        }
        return box.image
    }
}

/// Real game artwork (Steam library art or the `.exe`'s embedded icon) with a `GameMonogram` fallback.
/// Artwork is decoded on a background queue and cached, so list scrolling never touches the disk.
struct GameArtworkView: View {
    let entry: GameLibraryEntry
    var style: ArtworkStyle = .icon
    var size: CGFloat = 34
    /// Frame width for wide art (Steam header banners); `nil` keeps every artwork square.
    var wideWidth: CGFloat? = nil

    init(entry: GameLibraryEntry, style: ArtworkStyle = .icon, size: CGFloat = 34, wideWidth: CGFloat? = nil) {
        self.entry = entry
        self.style = style
        self.size = size
        self.wideWidth = wideWidth
    }

    var body: some View {
        ArtworkImageReader(entry: entry, style: style) { image in
            if let image {
                let wide = image.size.width > image.size.height * 1.3
                let width = wide ? (wideWidth ?? size) : size
                let radius = size * (wide ? 0.12 : 0.2)
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: width, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(DMColor.hairline, lineWidth: 1))
            } else {
                GameMonogram(title: entry.title, size: size)
            }
        }
    }
}

private struct ArtworkBox: @unchecked Sendable {
    let image: NSImage?
}

/// Community profile badge + note for entries seeded from `game_profiles.json`.
struct ProfilePresetPill: View {
    let entry: GameLibraryEntry
    let profile: GameProfile?

    var body: some View {
        let verified = profile?.isVerified ?? false
        VStack(alignment: .leading, spacing: DMSpacing.xs) {
            HStack(spacing: DMSpacing.sm) {
                DMPill(text: verified ? "Verified profile" : "Community profile",
                       systemImage: verified ? "checkmark.seal.fill" : "person.2",
                       tone: verified ? .success : .neutral)
                Text(profile?.title ?? entry.profileID ?? "Custom")
                    .font(DMFont.rowCaption.weight(.medium))
                    .lineLimit(1)
                if let profile {
                    Text(profile.verificationLabel)
                        .font(DMFont.rowCaption)
                        .foregroundStyle(DMColor.inkMuted)
                        .lineLimit(1)
                }
            }
            if let note = entry.profileNote, !note.isEmpty {
                Text(note)
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkMuted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(note)
            }
        }
    }
}

// MARK: - Hardware telemetry strip

/// One telemetry reading: semantic dot + neutral label.
struct PeripheralChip: View {
    let icon: String
    let text: String
    var tone: DMTone = .neutral

    var body: some View {
        HStack(spacing: 6) {
            DMStatusDot(tone: tone)
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(DMColor.inkFaint)
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(DMColor.inkMuted)
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// Calm single-line hairline strip for live display / refresh / HDR / controller / GPU state.
struct PeripheralStrip: View {
    @ObservedObject var monitor: PeripheralMonitor
    /// Opens the controller remapping / dead zone sheet when set.
    var onControllers: (() -> Void)? = nil
    /// Optional GPU readout appended to the strip.
    var gpuSummary: String? = nil

    var body: some View {
        let d = monitor.display
        HStack(spacing: DMSpacing.md) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DMSpacing.lg + 2) {
                    PeripheralChip(icon: "display", text: d.resolutionLabel, tone: d.isRetina ? .success : .neutral)
                        .help("\(d.displayName): \(d.pixelWidth)×\(d.pixelHeight) px, \(d.dpi) DPI LogPixels with Retina mode")
                    PeripheralChip(icon: "gauge.with.dots.needle.67percent", text: d.refreshLabel,
                                   tone: d.isProMotion ? .success : .neutral)
                        .help(d.variableRefresh ? "Variable refresh (ProMotion / Adaptive-Sync)" : "Fixed refresh rate")
                    PeripheralChip(icon: d.supportsHDR ? "sun.max" : "sun.min", text: d.hdrLabel,
                                   tone: d.supportsHDR ? .success : .neutral)
                        .help(String(format: "EDR headroom now %.2fx, maximum %.2fx", d.edrHeadroom, d.potentialEDRHeadroom))
                    if monitor.controllers.isEmpty {
                        PeripheralChip(icon: "gamecontroller", text: "No controller")
                            .help("Connect a Bluetooth or USB game controller; it appears here automatically.")
                    } else {
                        ForEach(monitor.controllers) { c in
                            PeripheralChip(icon: "gamecontroller", text: c.summary, tone: .success)
                                .help("\(c.productCategory)\(c.batteryState.map { " · \($0)" } ?? "")")
                        }
                    }
                    if let gpuSummary {
                        PeripheralChip(icon: "cpu", text: gpuSummary, tone: .success)
                    }
                }
                .padding(.vertical, DMSpacing.sm)
            }
            if let onControllers {
                Button("Controllers…", action: onControllers)
                    .buttonStyle(.borderless)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DMColor.accent)
                    .fixedSize()
                    .help("Remap buttons, tune stick dead zones and haptics, and test controller input live")
            }
        }
        .overlay(alignment: .top) { DMHairline() }
        .overlay(alignment: .bottom) { DMHairline() }
        .onAppear { monitor.refresh() }
    }
}

// MARK: - Sidebar row

struct GameRow: View {
    let entry: GameLibraryEntry
    let isRunning: Bool

    var body: some View {
        HStack(spacing: 10) {
            GameArtworkView(entry: entry, style: .icon, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if let api = LauncherStyle.primaryAPI(for: entry) {
                        Text(api)
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 0.5)
                            .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(.secondary.opacity(0.5), lineWidth: 1))
                    }
                    Text(LauncherStyle.compactMetadata(for: entry))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if isRunning {
                ProgressView().controlSize(.small)
                    .help("Running")
            } else if entry.isFavorite {
                Image(systemName: "star.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .help("Pinned Favorite")
                    .accessibilityLabel("Favorite")
            }
        }
        .padding(.vertical, 3)
        .help(LaunchDiagnostics.redactHome(entry.exePath))
    }
}

// MARK: - Status bar

struct LauncherStatusBar: View {
    @ObservedObject var vm: DirectMetalViewModel

    private var tone: DMTone {
        if vm.isRunning { return .warning }
        if vm.isScanning || vm.isCacheBusy { return .accent }
        return .success
    }

    private var separator: some View {
        Rectangle().fill(DMColor.hairlineStrong).frame(width: 1, height: 10)
    }

    var body: some View {
        HStack(spacing: DMSpacing.md - 2) {
            DMStatusDot(tone: tone, size: 7)
            Text(vm.statusMessage)
                .lineLimit(1)
                .truncationMode(.tail)
                .textSelection(.enabled)
                .foregroundStyle(DMColor.inkMuted)
            Spacer(minLength: DMSpacing.md)
            Group {
                Text("\(vm.library.count) game\(vm.library.count == 1 ? "" : "s")")
                separator
                HStack(spacing: 5) {
                    DMStatusDot(tone: vm.runtimePaths == nil ? .danger : .success)
                    Text(vm.runtimePaths == nil ? "Runtime missing" : "Runtime ready")
                }
                .foregroundStyle(vm.runtimePaths == nil ? DMColor.danger : DMColor.inkMuted)
                separator
                Text(vm.gpuSummary)
                separator
                Text("v\(RuntimeLauncher.appVersion())")
            }
            .foregroundStyle(DMColor.inkFaint)
            .lineLimit(1)
            .fixedSize()
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .padding(.horizontal, DMSpacing.md)
        .padding(.vertical, 5)
        .background(.bar)
    }
}

// MARK: - Library quick filter & sort

/// Sidebar quick filter chips. `matches` is pure so it is unit-testable and cheap to re-run on every keystroke.
enum LibraryFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case favorites = "★"
    case dx12 = "DX12"
    case dx11 = "DX11"
    case dx9 = "DX9"
    case x86 = "32-bit"

    var id: String { rawValue }

    /// Selection tint for the filter chip. Every filter shares the single interactive accent.
    var tint: Color { DMColor.accent }

    var help: String {
        switch self {
        case .all: return "Show every game in the library"
        case .favorites: return "Show pinned favorite games"
        case .dx12: return "Games importing Direct3D 12 (d3d12.dll)"
        case .dx11: return "Games importing Direct3D 11 (d3d11.dll)"
        case .dx9: return "Games importing Direct3D 9 (d3d9.dll)"
        case .x86: return "32-bit (x86) executables"
        }
    }

    func matches(_ entry: GameLibraryEntry) -> Bool {
        switch self {
        case .all: return true
        case .favorites: return entry.isFavorite
        case .dx12: return entry.detectedAPIs.contains("D3D12")
        case .dx11: return entry.detectedAPIs.contains("D3D11")
        case .dx9: return entry.detectedAPIs.contains("D3D9")
        case .x86: return entry.architecture == "x86"
        }
    }
}

/// Sidebar sort order. Sorting is stable: ties keep the library's stored order.
enum LibrarySort: String, CaseIterable, Identifiable {
    case recent = "Recent"
    case title = "Title A–Z"
    case mostPlayed = "Most Played"

    static let defaultsKey = "DirectMetal.librarySort"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .recent: return "clock"
        case .title: return "textformat"
        case .mostPlayed: return "flame"
        }
    }

    func sorted(_ entries: [GameLibraryEntry]) -> [GameLibraryEntry] {
        Array(entries.enumerated()).sorted { a, b in
            let x = a.element, y = b.element
            switch self {
            case .recent:
                // ISO-8601 UTC timestamps compare lexicographically; never-played ("") sinks to the bottom.
                let lx = x.lastPlayedUtc ?? "", ly = y.lastPlayedUtc ?? ""
                if lx != ly { return lx > ly }
            case .title:
                let order = x.title.localizedStandardCompare(y.title)
                if order != .orderedSame { return order == .orderedAscending }
            case .mostPlayed:
                if Int(x.totalPlaySeconds) != Int(y.totalPlaySeconds) { return x.totalPlaySeconds > y.totalPlaySeconds }
                if x.playCount != y.playCount { return x.playCount > y.playCount }
                let order = x.title.localizedStandardCompare(y.title)
                if order != .orderedSame { return order == .orderedAscending }
            }
            return a.offset < b.offset
        }.map(\.element)
    }
}

/// Compact sidebar filter chip: hairline outline at rest, accent tint when selected, tabular count.
struct FilterChip: View {
    let title: String
    let count: Int
    let tint: Color
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous)
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                Text("\(count)")
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? DMColor.accent.opacity(0.8) : DMColor.inkFaint)
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(isSelected ? DMColor.accent : (count == 0 ? DMColor.inkFaint : DMColor.inkMuted))
            .background(isSelected ? DMColor.accentSurface : Color.clear, in: shape)
            .overlay(shape.strokeBorder(isSelected ? DMColor.accent.opacity(0.35) : DMColor.hairline, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Launch diagnostics

/// Snapshot of one game launch, rendered as a copy-pasteable report for GitHub bug reports.
struct LaunchDiagnostics: Equatable {
    let gameID: String
    let title: String
    let exePath: String
    let architecture: String
    let detectedAPIs: [String]
    let startedAt: Date
    let elapsedSeconds: Double
    /// `nil` when the launch threw before the game process exited.
    let exitCode: Int32?
    let failure: String?
    let requestedEngine: String
    let activeEngine: String
    let sandboxed: Bool
    let cloneMs: Double?
    let prefixName: String
    let prefixPath: String
    let shaderCacheDir: String
    let controllerProfile: String
    let settings: String
    let extraArgs: String
    let gpuSummary: String
    let appVersion: String
    let runtimeVersion: String
    let macOSVersion: String

    var succeeded: Bool { failure == nil && exitCode == 0 }

    var outcomeText: String {
        if let failure { return "Launch failed: \(failure)" }
        return String(format: "exit=%d in %.1f s", exitCode ?? -1, elapsedSeconds)
    }

    /// Replaces the user's home directory with `~` so reports don't leak account names.
    static func redactHome(_ path: String, home: String = NSHomeDirectory()) -> String {
        guard !home.isEmpty, home != "/" else { return path }
        return path.replacingOccurrences(of: home, with: "~")
    }

    var fields: [(label: String, value: String)] {
        let r: (String) -> String = { LaunchDiagnostics.redactHome($0) }
        return [
            ("Game", "\(title) (\(architecture); \(detectedAPIs.isEmpty ? "Win32" : detectedAPIs.joined(separator: " + ")))"),
            ("Executable", r(exePath)),
            ("Started", GameLibraryManager.isoFormatter.string(from: startedAt)),
            ("Result", outcomeText),
            ("Engine", "\(activeEngine) (requested: \(requestedEngine))"),
            ("Sandbox", sandboxed ? "macOS Seatbelt" : "off"),
            ("APFS clone", cloneMs.map { String(format: "%.2f ms", $0) } ?? "—"),
            ("Prefix", "\(prefixName) → \(r(prefixPath))"),
            ("Shader cache", r(shaderCacheDir)),
            ("Controller", controllerProfile),
            ("Settings", settings),
            ("Extra args", extraArgs.isEmpty ? "—" : extraArgs),
            ("GPU", gpuSummary),
            ("macOS", macOSVersion),
            ("DirectMetal", "v\(appVersion) · MetalSharp-Wine \(runtimeVersion)"),
        ]
    }

    /// Plain-text report body (aligned `Label: value` lines).
    var reportBody: String {
        let width = (fields.map(\.label.count).max() ?? 0) + 2
        let lines = fields.map { f in (f.label + ":").padding(toLength: width, withPad: " ", startingAt: 0) + f.value }
        return (["DirectMetal Launch Diagnostics"] + lines).joined(separator: "\n")
    }

    /// GitHub-ready Markdown: the report body in a fenced block.
    var markdownReport: String { "```text\n\(reportBody)\n```\n" }
}

extension LaunchDiagnostics {
    /// Builds a snapshot after a launch finishes (or throws). Safe to call off the main thread.
    static func capture(entry e: GameLibraryEntry, startedAt: Date, result: LaunchResult?, failure: String?,
                        gpuSummary: String) -> LaunchDiagnostics {
        let resolved = ControllerMappingManager.resolvedProfile(for: e.id)
        let scope: String
        switch resolved.source {
        case "game": scope = "per-game profile"
        case "global": scope = "global profile"
        default: scope = "stock, no overrides"
        }
        let onOff: (Bool) -> String = { $0 ? "on" : "off" }
        return LaunchDiagnostics(
            gameID: e.id,
            title: e.title,
            exePath: e.exePath,
            architecture: e.architecture,
            detectedAPIs: e.detectedAPIs,
            startedAt: startedAt,
            elapsedSeconds: result?.elapsedSeconds ?? Date().timeIntervalSince(startedAt),
            exitCode: result?.exitCode,
            failure: failure,
            requestedEngine: e.engine.rawValue,
            activeEngine: result?.activeEngine ?? "not started",
            sandboxed: result?.sandboxed ?? e.enableSandbox,
            cloneMs: result?.cloneMs,
            prefixName: e.launchPrefixName,
            prefixPath: result?.prefixPath ?? PrefixManager().prefixURL(named: e.launchPrefixName).path,
            shaderCacheDir: result?.shaderCacheDir ?? RuntimeLauncher.shaderCacheRoot().path,
            controllerProfile: "\(resolved.profile.preset.displayName) (\(scope))",
            settings: "perf=\(e.perfProfile.rawValue) dx9=\(e.dx9Backend.rawValue) metalfx=\(e.launchUpscaleMode ?? "off") "
                + "fpsCap=\(e.fpsCap > 0 ? "\(e.fpsCap)" : "uncapped") "
                + "retina=\(onOff(e.retinaMode)) hud=\(onOff(e.enableHUD))",
            extraArgs: e.extraArgs.trimmingCharacters(in: .whitespacesAndNewlines),
            gpuSummary: gpuSummary,
            appVersion: RuntimeLauncher.appVersion(),
            runtimeVersion: AppUpdater.installedRuntimeVersion(),
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString
        )
    }
}

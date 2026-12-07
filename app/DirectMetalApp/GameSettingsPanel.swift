import AppKit
import SwiftUI

// Consumer quick controls for the Game Page, plus the power-user "Play & Graphics" and
// "Environment & Mods" inspector tabs shown under Advanced & Troubleshooting.
// Every row is a DMSettingRow / DMFieldRow / DMKeyValueRow so labels and controls share the same edges.

// MARK: - Quick controls (consumer, jargon-free)

struct GameQuickControlsCard: View {
    @ObservedObject var vm: DirectMetalViewModel
    @ObservedObject var peripherals: PeripheralMonitor
    let entry: GameLibraryEntry

    private static let frameRateChoices: [(cap: Int, label: String)] = [
        (0, "Auto"), (120, "120 FPS"), (60, "60 FPS"), (40, "40 FPS"), (30, "30 FPS"),
    ]

    /// Standard choices plus the game's current cap when it was set to something else in Advanced.
    private func frameRateOptions(_ e: GameLibraryEntry) -> [(cap: Int, label: String)] {
        var out = Self.frameRateChoices
        if !out.contains(where: { $0.cap == e.fpsCap }) {
            out.append((e.fpsCap, "\(e.fpsCap) FPS"))
        }
        return out
    }

    private var controllerCaption: String {
        guard let first = peripherals.controllers.first else { return "No controller connected" }
        let extra = peripherals.controllers.count - 1
        return first.summary + (extra > 0 ? " +\(extra) more" : "")
    }

    var body: some View {
        let e = entry
        let preset = SimpleQualityPreset.infer(from: e)
        let presetBinding = Binding<SimpleQualityPreset>(
            get: { SimpleQualityPreset.infer(from: e) },
            set: { vm.applySimplePreset($0, for: e) }
        )
        DMSection("Quick Settings") {
            DMFormCard {
                DMSettingRow(title: "Graphics Preset", caption: preset.caption) {
                    Picker("Graphics Preset", selection: presetBinding) {
                        ForEach(SimpleQualityPreset.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                DMSettingRow(title: "Frame Rate Limit", caption: "Lower limits run cooler and quieter") {
                    Picker("Frame Rate Limit", selection: Binding(
                        get: { vm.library.first(where: { $0.id == e.id })?.fpsCap ?? e.fpsCap },
                        set: { cap in
                            vm.update(e.id) { $0.fpsCap = cap }
                            vm.showToast(cap == 0 ? "Frame rate limit: Auto" : "Frame rate limit: \(cap) FPS",
                                         systemImage: "gauge.with.dots.needle.67percent", tone: .neutral)
                        }
                    )) {
                        ForEach(frameRateOptions(e), id: \.cap) { opt in
                            Text(opt.label).tag(opt.cap)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 130)
                }
                DMSettingRow(title: "Show FPS Counter", caption: "Frame rate overlay while you play") {
                    Toggle("Show FPS Counter", isOn: Binding(
                        get: { vm.library.first(where: { $0.id == e.id })?.enableHUD ?? e.enableHUD },
                        set: { enabled in
                            vm.update(e.id) { $0.enableHUD = enabled }
                            vm.showToast(enabled ? "FPS counter enabled" : "FPS counter off",
                                         systemImage: "speedometer", tone: .neutral)
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                DMSettingRow(title: "Controller", caption: controllerCaption, showsDivider: false) {
                    HStack(spacing: DMSpacing.sm) {
                        DMStatusDot(tone: peripherals.controllers.isEmpty ? .neutral : .success)
                        Button("Configure…") { vm.openControllers() }
                            .buttonStyle(DMSecondaryButtonStyle())
                            .help("Remap buttons, tune dead zones and haptics, and test input live")
                    }
                }
            }
        }
        .onAppear { peripherals.refresh() }
    }
}

// MARK: - Play & Graphics

struct GamePlaySettingsTab: View {
    @ObservedObject var vm: DirectMetalViewModel
    @ObservedObject var peripherals: PeripheralMonitor
    let entry: GameLibraryEntry

    var body: some View {
        let e = entry
        VStack(alignment: .leading, spacing: DMSpacing.xl) {
            DMSection("Runtime", systemImage: "cpu") {
                DMFormCard {
                    DMSettingRow(title: "Execution Engine", caption: "Auto picks ARM64EC + FEX when the title supports it") {
                        Picker("Execution Engine", selection: vm.binding(e, \.engine)) {
                            Text("Auto").tag(ExecutionEngine.auto)
                            Text("ARM64EC + FEX").tag(ExecutionEngine.arm64ec)
                            Text("Rosetta 2").tag(ExecutionEngine.rosetta)
                        }
                        .pickerStyle(.segmented)
                    }
                    DMSettingRow(title: "Performance Mode") {
                        Picker("Performance Mode", selection: vm.binding(e, \.perfProfile)) {
                            Text("Balanced").tag(PerfProfile.balanced)
                            Text("Ultra").tag(PerfProfile.ultra)
                        }
                        .pickerStyle(.segmented)
                    }
                    DMSettingRow(title: "Direct3D 9 Backend", caption: "Only used by Direct3D 9 titles") {
                        Picker("Direct3D 9 Backend", selection: vm.binding(e, \.dx9Backend)) {
                            Text("Auto").tag(DX9Backend.auto)
                            Text("WineD3D").tag(DX9Backend.wined3d)
                            Text("DXVK").tag(DX9Backend.dxvk)
                        }
                        .pickerStyle(.segmented)
                    }
                    DMSettingRow(title: "Wine Prefix", caption: "APFS copy-on-write clone per launch", showsDivider: false) {
                        HStack(spacing: DMSpacing.xs) {
                            TextField("default", text: vm.binding(e, \.prefixName))
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 180)
                            Menu {
                                if vm.prefixes.isEmpty {
                                    Text("No prefixes yet")
                                } else {
                                    ForEach(vm.prefixes, id: \.self) { name in
                                        Button(name) { vm.update(e.id) { $0.prefixName = name } }
                                    }
                                }
                            } label: {
                                Image(systemName: "chevron.up.chevron.down")
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .help("Use an existing APFS CoW prefix")
                        }
                    }
                }
            }

            DMSection("Graphics", systemImage: "sparkles.tv") {
                DMFormCard {
                    DMSettingRow(title: "MetalFX Upscaling", caption: upscalerCaption(e)) {
                        Picker("MetalFX Upscaling", selection: vm.binding(e, \.upscaleMode)) {
                            ForEach(LauncherStyle.metalFXOptions, id: \.tag) { opt in
                                Text(opt.label).tag(opt.tag)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(width: 170)
                    }
                    DMSettingRow(title: "Frame Rate Cap", caption: "40 FPS paces cleanly 3:1 on 120 Hz ProMotion") {
                        Picker("Frame Rate Cap", selection: vm.binding(e, \.fpsCap)) {
                            ForEach(LauncherStyle.fpsCapOptions, id: \.cap) { opt in
                                Text(opt.label).tag(opt.cap)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(width: 170)
                        .help("Frame-rate limiter for Mullion (dxgi.maxFrameRate), DXMT & DXVK")
                    }
                    DMSettingRow(title: "Retina Resolution", caption: "Native pixels with 192 DPI LogPixels") {
                        Toggle("Retina Resolution", isOn: vm.binding(e, \.retinaMode))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    DMSettingRow(title: "Metal Performance HUD", caption: "Frame time, GPU and memory overlay", showsDivider: false) {
                        HStack(spacing: DMSpacing.md) {
                            Button("Customize…") { vm.openHUDCustomizer() }
                                .buttonStyle(.borderless)
                                .foregroundStyle(DMColor.accent)
                                .help("Choose HUD position, scale and metrics (⇧⌘M)")
                            Toggle("Metal Performance HUD", isOn: vm.binding(e, \.enableHUD))
                                .toggleStyle(.switch)
                                .controlSize(.small)
                        }
                    }
                }
            }

            DMSection("Input & Isolation", systemImage: "gamecontroller") {
                DMFormCard {
                    DMSettingRow(title: "Game Controller", caption: controllerCaption) {
                        Button("Configure…") { vm.showControllerSheet = true }
                            .buttonStyle(DMSecondaryButtonStyle())
                            .help("Remap buttons, tune dead zones and haptics, and test input live")
                    }
                    DMSettingRow(title: "Seatbelt Sandbox", caption: "Run inside a macOS Seatbelt profile", showsDivider: false) {
                        Toggle("Seatbelt Sandbox", isOn: vm.binding(e, \.enableSandbox))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
            }

            communityProfileSection(e)
        }
    }

    private var controllerCaption: String {
        guard let first = peripherals.controllers.first else { return "No controller connected" }
        let extra = peripherals.controllers.count - 1
        return first.summary + (extra > 0 ? " +\(extra) more" : "")
    }

    private func upscalerCaption(_ e: GameLibraryEntry) -> String {
        e.detectedUpscalers.isEmpty
            ? "Spatial upscaling for any title"
            : "\(e.detectedUpscalers.joined(separator: ", ")) bridged to MetalFX"
    }

    private func communityProfileSection(_ e: GameLibraryEntry) -> some View {
        let matched = vm.profile(for: e)
        let diff = ConfigDiffEngine.diff(entry: e, profile: matched)
        return DMSection(title: "Community Profile", systemImage: "person.2") {
            Button("Browse Profiles") { vm.openProfileBrowser() }
                .buttonStyle(.borderless)
                .foregroundStyle(DMColor.accent)
                .help("Browse the community game profile database (⇧⌘B)")
        } content: {
            DMCard {
                VStack(alignment: .leading, spacing: DMSpacing.md) {
                    if e.profileID != nil || e.profileNote != nil {
                        ProfilePresetPill(entry: e, profile: matched)
                    } else {
                        Text("No community profile matched this executable. Tuned settings can be saved as a local profile.")
                            .font(DMFont.rowCaption)
                            .foregroundStyle(DMColor.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    DMHairline()
                    HStack(spacing: DMSpacing.sm) {
                        if diff.hasCustomizations {
                            DMPill(text: "\(diff.modifiedCount) customized", tone: .accent)
                        } else {
                            DMPill(text: "Matches baseline", systemImage: "checkmark")
                        }
                        Text(diff.baselineName)
                            .font(DMFont.rowCaption)
                            .foregroundStyle(DMColor.inkMuted)
                            .lineLimit(1)
                        Spacer(minLength: DMSpacing.sm)
                        if diff.hasCustomizations {
                            Button(matched != nil ? "Reset to Preset" : "Reset to Defaults") {
                                vm.update(e.id) { ConfigDiffEngine.resetSettings(of: &$0, using: matched) }
                                vm.statusMessage = "Reset \(e.title) settings to \(diff.baselineName)."
                            }
                            .buttonStyle(DMSecondaryButtonStyle())
                            .help("Restore per-game settings to \(diff.baselineName) (playtime, favorites, and prefix stay untouched)")
                        }
                        Button("Save as Profile…") { vm.openCustomProfileEditor() }
                            .buttonStyle(DMSecondaryButtonStyle())
                            .help("Save these settings as a local profile overlay or copy a validated community PR snippet")
                    }
                }
            }
        }
    }
}

// MARK: - Environment & Mods

struct GameEnvironmentTab: View {
    @ObservedObject var vm: DirectMetalViewModel
    let entry: GameLibraryEntry
    let driftItem: ExecutableDriftItem?
    let isVerifying: Bool
    let onVerify: () -> Void

    @State private var modReport: ModLoaderScanReport?
    @State private var modScanning = false
    @State private var modScanToken = 0

    var body: some View {
        let e = entry
        VStack(alignment: .leading, spacing: DMSpacing.xl) {
            DMSection("Launch Options", systemImage: "terminal") {
                DMFormCard {
                    DMFieldRow(title: "Launch Arguments", caption: "Passed to the game executable") {
                        TextField("e.g. -windowed -dx11 \"-name=With Spaces\"", text: vm.binding(e, \.extraArgs))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                    DMFieldRow(title: "Environment Variables", caption: "KEY=VALUE, space separated", showsDivider: false) {
                        VStack(alignment: .leading, spacing: DMSpacing.sm) {
                            TextField("e.g. WINEDLLOVERRIDES=\"version=n,b\" LC_ALL=ja_JP.UTF-8", text: vm.binding(e, \.customEnv))
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                                .help("Quotes supported; WINEDLLOVERRIDES appends safely; WINEPREFIX/DYLD_* are blocked")
                            envAdvisories(e)
                        }
                    }
                }
            }
            modLoadersSection
            executableSection(e)
        }
        .task(id: "\(e.exePath)#\(modScanToken)") { await scanMods(e.exePath) }
    }

    // Inline LaunchEnvValidator advisories

    @ViewBuilder
    private func envAdvisories(_ e: GameLibraryEntry) -> some View {
        if !e.customEnv.isEmpty || !e.extraArgs.isEmpty {
            let report = LaunchEnvValidator.validate(entry: e)
            if !report.isClean {
                VStack(alignment: .leading, spacing: DMSpacing.sm) {
                    ForEach(report.issues.prefix(4)) { issue in
                        let tone: DMTone = issue.severity == .error ? .danger : (issue.severity == .warning ? .warning : .accent)
                        HStack(alignment: .firstTextBaseline, spacing: DMSpacing.sm) {
                            DMStatusDot(tone: tone)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(issue.keyOrToken): \(issue.message)")
                                    .font(DMFont.rowCaption.weight(.medium))
                                Text(issue.suggestion)
                                    .font(DMFont.rowCaption)
                                    .foregroundStyle(DMColor.inkMuted)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if report.issues.count > 4 {
                        Text("+\(report.issues.count - 4) more advisories. Run `DirectMetal library lint` for details.")
                            .font(DMFont.rowCaption)
                            .foregroundStyle(DMColor.inkMuted)
                    }
                }
                .padding(DMSpacing.md - 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((report.hasErrors ? DMTone.danger : DMTone.warning).fill,
                            in: RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous))
            }
        }
    }

    // Mod loaders (ModLoaderDetector, scanned off the main thread)

    private var modLoadersSection: some View {
        DMSection(title: "Mod Loaders & DLL Overrides", systemImage: "puzzlepiece.extension") {
            HStack(spacing: DMSpacing.sm) {
                if modScanning { ProgressView().controlSize(.mini) }
                Button("Rescan") { modScanToken &+= 1 }
                    .buttonStyle(.borderless)
                    .foregroundStyle(DMColor.accent)
                    .disabled(modScanning)
            }
        } content: {
            DMCard {
                if let report = modReport, report.isModded {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(report.detectedLoaders.enumerated()), id: \.element.id) { idx, loader in
                            modLoaderRow(loader)
                            if idx < report.detectedLoaders.count - 1 { DMHairline() }
                        }
                        if let overrides = report.mergedWineDllOverrides, !overrides.isEmpty {
                            DMHairline()
                            HStack(spacing: DMSpacing.sm) {
                                Text("WINEDLLOVERRIDES").font(DMFont.eyebrow).tracking(0.6).foregroundStyle(DMColor.inkMuted)
                                DMValueText(text: overrides, monospaced: true)
                                Spacer(minLength: DMSpacing.sm)
                                Button("Copy") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString("WINEDLLOVERRIDES=\"\(overrides)\"", forType: .string)
                                    vm.statusMessage = "Copied suggested WINEDLLOVERRIDES for \(entry.title)."
                                }
                                .buttonStyle(DMSecondaryButtonStyle())
                            }
                            .padding(.top, DMSpacing.md)
                        }
                    }
                } else {
                    HStack(spacing: DMSpacing.sm) {
                        DMStatusDot(tone: .neutral)
                        Text(modScanning ? "Scanning the game folder…" : "No mod loaders or DLL proxies detected in the game folder.")
                            .font(DMFont.rowCaption)
                            .foregroundStyle(DMColor.inkMuted)
                    }
                }
            }
        }
    }

    private func modLoaderRow(_ loader: DetectedModLoader) -> some View {
        let tone: DMTone = switch loader.severity {
        case .info: .neutral
        case .recommendedOverride: .accent
        case .conflictWarning: .warning
        }
        return VStack(alignment: .leading, spacing: DMSpacing.xs) {
            HStack(spacing: DMSpacing.sm) {
                Text(loader.name).font(DMFont.rowLabel.weight(.medium))
                DMPill(text: loader.severity.displayLabel, tone: tone)
                Spacer(minLength: 0)
            }
            Text(loader.advice)
                .font(DMFont.rowCaption)
                .foregroundStyle(DMColor.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            if !loader.evidenceFiles.isEmpty {
                Text(loader.evidenceFiles.prefix(4).joined(separator: "  "))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(DMColor.inkFaint)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.vertical, DMSpacing.sm)
    }

    private func scanMods(_ exePath: String) async {
        modScanning = true
        let report = await withCheckedContinuation { (cont: CheckedContinuation<ModLoaderScanReport, Never>) in
            DispatchQueue.global(qos: .utility).async {
                cont.resume(returning: ModLoaderDetector.scan(exePath: exePath))
            }
        }
        if !Task.isCancelled { modReport = report }
        modScanning = false
    }

    // Executable (PEInspector + ExecutableDriftDetector)

    private func executableSection(_ e: GameLibraryEntry) -> some View {
        DMSection(title: "Executable", systemImage: "doc.viewfinder") {
            HStack(spacing: DMSpacing.md) {
                if isVerifying { ProgressView().controlSize(.mini) }
                Button("Verify") { onVerify() }
                    .disabled(isVerifying)
                    .help("Compare the stored PE profile against the executable on disk")
                Button("Re-inspect") { vm.reinspect(e) }
                    .help("Re-read the PE headers and refresh detected APIs")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(DMColor.accent)
        } content: {
            DMCard(padding: 0) {
                VStack(spacing: 0) {
                    DMKeyValueRow(label: "Path") {
                        HStack(spacing: DMSpacing.sm) {
                            DMValueText(text: LaunchDiagnostics.redactHome(e.exePath), monospaced: true)
                            Spacer(minLength: 0)
                            Button("Reveal in Finder") { vm.revealInFinder(e) }
                                .buttonStyle(.borderless)
                                .font(DMFont.rowCaption.weight(.medium))
                                .foregroundStyle(DMColor.accent)
                                .fixedSize()
                        }
                    }
                    DMKeyValueRow(label: "Architecture") {
                        HStack(spacing: DMSpacing.sm) {
                            ArchPill(architecture: e.architecture)
                            Text(e.architecture == "x86" ? "32-bit" : (e.architecture == "unknown" ? "Unknown" : "64-bit"))
                                .foregroundStyle(DMColor.inkMuted)
                        }
                    }
                    DMKeyValueRow(label: "Graphics APIs") {
                        HStack(spacing: DMSpacing.xs) {
                            if e.detectedAPIs.isEmpty {
                                Text("None detected (Win32)").foregroundStyle(DMColor.inkMuted)
                            } else {
                                ForEach(LauncherStyle.apiBadges(for: e).filter { $0.text != "MetalFX" }) { BadgeView(badge: $0) }
                                Text(e.detectedAPIs.joined(separator: " + "))
                                    .foregroundStyle(DMColor.inkMuted)
                                    .lineLimit(1)
                                    .padding(.leading, DMSpacing.xs)
                            }
                        }
                    }
                    DMKeyValueRow("Upscaler Bridge", e.detectedUpscalers.isEmpty
                                  ? "None detected · MetalFX spatial available"
                                  : "\(e.detectedUpscalers.joined(separator: ", ")) → MetalFX")
                    DMKeyValueRow("Build Cache Key", "\(e.buildHash)_\(vm.gpuInfo.cacheKey)", monospaced: true)
                    if let info = StorePill.info(e.storeSource) {
                        DMKeyValueRow("Storefront", e.storeGameID.map { "\(info.label) · ID \($0)" }
                            ?? e.steamAppID.map { "\(info.label) · app \($0)" } ?? info.label)
                    }
                    DMKeyValueRow(label: "Integrity", showsDivider: false) {
                        driftReadout
                    }
                }
                .padding(.horizontal, DMSpacing.lg)
                .padding(.vertical, DMSpacing.xs)
            }
        }
    }

    @ViewBuilder
    private var driftReadout: some View {
        if let item = driftItem {
            let tone: DMTone = switch item.status {
            case .unchanged: .success
            case .updated: .accent
            case .missing: .danger
            case .unreadable: .warning
            }
            HStack(spacing: DMSpacing.sm) {
                DMPill(text: item.status.rawValue.capitalized, tone: tone)
                Text(item.recommendation)
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkMuted)
                    .lineLimit(2)
                    .help(item.recommendation)
            }
        } else {
            Text(isVerifying ? "Verifying…" : "Not verified this session")
                .foregroundStyle(DMColor.inkMuted)
        }
    }
}

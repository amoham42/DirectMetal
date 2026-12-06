import AppKit
import Foundation
import SwiftUI

// System Health, Shader Cache & Apple Silicon Benchmark Sheet.
// Hosts the SystemHealthSheet shell/header/footer and the live 9-point System Doctor tab
// (off-main-thread diagnostics runner, check rows, and Markdown export).
// Shader Cache maintenance and Apple Silicon benchmark tabs live in ShaderCacheAndBenchTabs.swift.

// MARK: - Models

enum SystemHealthTab: String, CaseIterable, Identifiable {
    case doctor = "System Doctor"
    case shaderCache = "Shader Cache"
    case storage = "Storage"
    case benchmark = "Benchmark"

    var id: String { rawValue }
}

enum DoctorCheckSeverity: String, Sendable {
    case ok
    case warn
    case fail

    var iconName: String {
        switch self {
        case .ok: return "checkmark.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .fail: return "xmark.octagon.fill"
        }
    }

    var color: Color {
        switch self {
        case .ok: return DMColor.success
        case .warn: return DMColor.warning
        case .fail: return DMColor.danger
        }
    }

    var tone: DMTone {
        switch self {
        case .ok: return .success
        case .warn: return .warning
        case .fail: return .danger
        }
    }

    var tag: String {
        switch self {
        case .ok: return "OK"
        case .warn: return "WARN"
        case .fail: return "FAIL"
        }
    }
}

struct DoctorCheckItem: Identifiable, Sendable {
    let id: String
    let title: String
    let severity: DoctorCheckSeverity
    let summary: String
    let remediation: String?
}

struct DoctorSnapshot: Sendable {
    let appVersion: String
    let capturedAt: Date
    let checks: [DoctorCheckItem]

    var passedCount: Int { checks.filter { $0.severity == .ok }.count }
    var warningCount: Int { checks.filter { $0.severity == .warn }.count }
    var failureCount: Int { checks.filter { $0.severity == .fail }.count }

    var overallSeverity: DoctorCheckSeverity {
        if failureCount > 0 { return .fail }
        if warningCount > 0 { return .warn }
        return .ok
    }

    var overallLabel: String {
        if failureCount > 0 {
            return "\(failureCount) failure\(failureCount == 1 ? "" : "s")"
        }
        if warningCount > 0 {
            return "\(passedCount)/\(checks.count) ok · \(warningCount) warning\(warningCount == 1 ? "" : "s")"
        }
        return "All \(checks.count) checks passed"
    }

    /// Generates a GitHub-ready Markdown diagnostics report with `$HOME` redacted to `~`.
    func markdownReport(home: String = NSHomeDirectory()) -> String {
        let redact: (String) -> String = { LaunchDiagnostics.redactHome($0, home: home) }
        let ts = GameLibraryManager.isoFormatter.string(from: capturedAt)
        var lines: [String] = [
            "### DirectMetal System Diagnostics (v\(appVersion))",
            "",
            "- **Captured:** \(ts)",
            "- **Summary:** \(passedCount) ok, \(warningCount) warning(s), \(failureCount) failure(s) (`\(overallSeverity.tag)`)",
            "",
            "| Status | Check | Details |",
            "| :--- | :--- | :--- |",
        ]
        for check in checks {
            let safeSummary = redact(check.summary).replacingOccurrences(of: "|", with: "\\|")
            var detail = safeSummary
            if let rem = check.remediation, !rem.isEmpty {
                let safeRem = redact(rem).replacingOccurrences(of: "|", with: "\\|")
                detail += "<br>_Hint: \(safeRem)_"
            }
            lines.append("| `\(check.severity.tag)` | **\(check.title)** | \(detail) |")
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }
}

// MARK: - System Doctor runner (off-main-thread work)

private enum SystemDoctorProbe {
    /// Runs the 9-point read-only diagnostics off the main thread.
    /// Display & controller snapshots are captured on `@MainActor` first so AppKit HDR/ProMotion
    /// telemetry is preserved without touching UI APIs from a background queue.
    static func runDoctor(
        display: DisplayCapabilities,
        controllers: [ConnectedControllerInfo]
    ) -> DoctorSnapshot {
        let fm = FileManager.default
        var checks: [DoctorCheckItem] = []

        // 1. GPU / Metal 3/4 + UMA working set
        let hw = RuntimeLauncher.queryHardwareInfo()
        if hw.hasUnifiedMemory && hw.supportsMetal3 {
            let metalTier = hw.supportsMetal4 ? "Metal 4" : "Metal 3"
            let fxLabel = hw.supportsMetal4FX ? "Metal 4 FX" : (hw.supportsMetalFXTemporal ? "MetalFX Temporal + Spatial" : "MetalFX Spatial")
            let rtLabel = hw.supportsRaytracing ? ", RT" : ""
            checks.append(DoctorCheckItem(
                id: "gpu_metal",
                title: "Apple Silicon GPU & Metal",
                severity: .ok,
                summary: "\(hw.gpuName) (\(hw.gpuFamily), \(String(format: "%.1f", hw.workingSetGiB)) GiB UMA, \(metalTier) + \(fxLabel)\(rtLabel))",
                remediation: nil
            ))
        } else {
            checks.append(DoctorCheckItem(
                id: "gpu_metal",
                title: "Apple Silicon GPU & Metal",
                severity: .fail,
                summary: "Unsupported GPU (\(hw.gpuName) / \(hw.gpuFamily)) — Apple Silicon with Metal 3+ required",
                remediation: "Run DirectMetal on an Apple Silicon Mac (M1 or newer)."
            ))
        }

        // 2. macOS post-Rosetta tier
        let osVer = ProcessInfo.processInfo.operatingSystemVersion
        let is26_4Plus = (osVer.majorVersion > 26) || (osVer.majorVersion == 26 && osVer.minorVersion >= 4)
        if is26_4Plus {
            checks.append(DoctorCheckItem(
                id: "macos_tier",
                title: "macOS Post-Rosetta Tier",
                severity: .ok,
                summary: "macOS \(hw.macosVersion) (\(hw.macosBuild)) — full 100% post-Rosetta 64-bit & 32-bit ARM64EC + FL 12_2",
                remediation: nil
            ))
        } else if osVer.majorVersion >= 15 {
            checks.append(DoctorCheckItem(
                id: "macos_tier",
                title: "macOS Post-Rosetta Tier",
                severity: .warn,
                summary: "macOS \(hw.macosVersion) (\(hw.macosBuild)) — 64-bit ARM64EC ready; 32-bit titles need --include-rosetta",
                remediation: "Upgrade to macOS 26.4+ for native 32-bit ARM64EC + Metal 4, or package with --include-rosetta."
            ))
        } else {
            checks.append(DoctorCheckItem(
                id: "macos_tier",
                title: "macOS Post-Rosetta Tier",
                severity: .fail,
                summary: "macOS \(hw.macosVersion) is below the macOS 15.0 Sequoia minimum",
                remediation: "Upgrade to macOS 15.0 Sequoia or newer."
            ))
        }

        // 3. ARM64EC runtime + codesign status
        let rtStatus = RuntimeManager.status(checkCodesign: true, measureDisk: false)
        if rtStatus.installed {
            let sigOK = rtStatus.codesignValid ?? true
            let sigText: String
            if let valid = rtStatus.codesignValid {
                sigText = valid ? "codesign valid" : "codesign unverified"
            } else {
                sigText = "codesign n/a"
            }
            checks.append(DoctorCheckItem(
                id: "arm64ec_runtime",
                title: "ARM64EC + FEX Runtime",
                severity: sigOK ? .ok : .warn,
                summary: "MetalSharp-Wine \(rtStatus.version) (\(rtStatus.source.rawValue), \(sigText))",
                remediation: sigOK ? nil : "Reinstall the runtime from Software Updates or run `DirectMetal runtime install --force`."
            ))
        } else {
            checks.append(DoctorCheckItem(
                id: "arm64ec_runtime",
                title: "ARM64EC + FEX Runtime",
                severity: .warn,
                summary: "ARM64EC runtime not installed yet (DirectMetal-Lite mode)",
                remediation: "Use the in-app installer card or run `DirectMetal runtime install`."
            ))
        }

        // 4. Bundled graphics layers & D3D12 placed-resource guard
        let resolved = try? RuntimeLauncher.resolveRuntimePaths()
        let bundled = RuntimeLauncher.resolveBundledResources(runtimeRoot: resolved?.runtimeRoot)
        let vkLayer = bundled.vkCompatLayerDir ?? resolved?.vkCompatLayerDir
        let mullionConf = bundled.mullionConfig ?? resolved?.mullionConfig
        let guardPaths: [URL] = [
            Bundle.main.resourceURL?.appendingPathComponent("guards/d3d12_x64.dll"),
            URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("build/dm_d3d12_placed_guard/d3d12_x64.dll"),
        ].compactMap { $0 }
        let hasGuard = guardPaths.contains { fm.fileExists(atPath: $0.path) }
        if vkLayer != nil && (hasGuard || is26_4Plus) {
            let confText = mullionConf != nil ? "mullion.conf ready" : "mullion.conf default"
            checks.append(DoctorCheckItem(
                id: "graphics_layers",
                title: "Bundled Graphics Layers",
                severity: .ok,
                summary: "VK compat layer ready; \(confText); D3D12 guard \(hasGuard ? "bundled" : "native on macOS \(hw.macosVersion)")",
                remediation: nil
            ))
        } else {
            checks.append(DoctorCheckItem(
                id: "graphics_layers",
                title: "Bundled Graphics Layers",
                severity: .warn,
                summary: "VK compat layer=\(vkLayer != nil ? "ready" : "missing"), mullion.conf=\(mullionConf != nil ? "ready" : "missing"), D3D12 guard=\(hasGuard ? "bundled" : "missing")",
                remediation: "Rebuild with `make app-lite` or reinstall from an official DirectMetal DMG."
            ))
        }

        // 5. Base prefix readiness
        if let root = resolved?.arm64ecRoot {
            let unpacked = root.appendingPathComponent("\(BasePrefixHydrator.unpackedDirName)/system.reg")
            if fm.fileExists(atPath: unpacked.path) {
                checks.append(DoctorCheckItem(
                    id: "base_prefix",
                    title: "Base Prefix Readiness",
                    severity: .ok,
                    summary: "Golden ARM64EC base prefix ready (APFS CoW clones in ~0.4 ms)",
                    remediation: nil
                ))
            } else if let fp = try? BasePrefixHydrator.readFingerprint(runtimeRoot: root) {
                let hydrated = BasePrefixHydrator.hydratedDestination(fingerprint: fp)
                let ready = fm.fileExists(atPath: hydrated.appendingPathComponent(BasePrefixHydrator.markerFileName).path)
                checks.append(DoctorCheckItem(
                    id: "base_prefix",
                    title: "Base Prefix Readiness",
                    severity: .ok,
                    summary: ready
                        ? "Dehydrated base prefix hydrated (\(fp), zero-copy APFS ready)"
                        : "Dehydrated base prefix staged (\(fp); hydrates automatically in ~150 ms on first launch)",
                    remediation: nil
                ))
            } else {
                checks.append(DoctorCheckItem(
                    id: "base_prefix",
                    title: "Base Prefix Readiness",
                    severity: .warn,
                    summary: "Base prefix not initialized under \(LaunchDiagnostics.redactHome(root.path))",
                    remediation: "Reinstall the runtime via `DirectMetal runtime install --force`."
                ))
            }
        } else {
            checks.append(DoctorCheckItem(
                id: "base_prefix",
                title: "Base Prefix Readiness",
                severity: .warn,
                summary: "Waiting for ARM64EC runtime installation",
                remediation: "Install the MetalSharp-Wine runtime first."
            ))
        }

        // 6. Display Retina / ProMotion / HDR
        if display.displayAvailable {
            checks.append(DoctorCheckItem(
                id: "display",
                title: "Display (Retina / ProMotion / HDR)",
                severity: .ok,
                summary: "\(display.displayName) — \(display.resolutionLabel) (\(display.pixelWidth)×\(display.pixelHeight) px, \(display.dpi) DPI), \(display.refreshLabel), \(display.hdrLabel)",
                remediation: nil
            ))
        } else {
            checks.append(DoctorCheckItem(
                id: "display",
                title: "Display (Retina / ProMotion / HDR)",
                severity: .warn,
                summary: "No active GUI display detected (headless / SSH session)",
                remediation: nil
            ))
        }

        // 7. Shader Cache & Community Profiles
        let cache = RuntimeLauncher.queryShaderCache()
        let profiles = GameProfileRegistry.load()
        let cacheMiB = Double(cache.totalBytes) / (1024.0 * 1024.0)
        checks.append(DoctorCheckItem(
            id: "cache_and_profiles",
            title: "Shader Cache & Community Profiles",
            severity: profiles.profiles.isEmpty ? .warn : .ok,
            summary: String(
                format: "Shader cache: %d title%@ (%d file%@, %.2f MiB) · %d community profile%@ loaded",
                cache.entryCount, cache.entryCount == 1 ? "" : "s",
                cache.fileCount, cache.fileCount == 1 ? "" : "s",
                cacheMiB,
                profiles.profiles.count, profiles.profiles.count == 1 ? "" : "s"
            ),
            remediation: profiles.profiles.isEmpty ? "Re-package DirectMetal so runtime/profiles/game_profiles.json is bundled." : nil
        ))

        // 8. Connected Game Controllers
        let ctrlSummary: String
        if controllers.isEmpty {
            ctrlSummary = "No physical gamepads connected (SDL remapper ready)"
        } else {
            ctrlSummary = controllers.map(\.summary).joined(separator: " · ")
        }
        checks.append(DoctorCheckItem(
            id: "controllers",
            title: "Game Controllers (GCController)",
            severity: .ok,
            summary: ctrlSummary,
            remediation: nil
        ))

        // 9. Security / SIP / SSV / Secure Enclave
        let att = DirectMetalAttestation.collectStatus()
        let secOK = att.sipEnabled && att.ssvSealed && att.secureEnclaveAvailable
        checks.append(DoctorCheckItem(
            id: "security",
            title: "Security, SIP, SSV & Secure Enclave",
            severity: secOK ? .ok : .warn,
            summary: "SIP=\(att.sipEnabled ? "enabled" : "disabled"), SSV=\(att.ssvSealed ? "sealed" : "unsealed"), Secure Enclave=\(att.secureEnclaveAvailable ? "active" : "unavailable"), Hardened Runtime=\(att.hardenedRuntime ? "on" : "off"), DCAppAttest=\(att.dcAppAttestSupported ? "ready" : "unsupported")",
            remediation: secOK ? nil : "Keep SIP and Signed System Volume (SSV) enabled for full hardware-backed attestation."
        ))

        return DoctorSnapshot(
            appVersion: RuntimeLauncher.appVersion(),
            capturedAt: Date(),
            checks: checks
        )
    }

    static func runDoctorAsync(
        display: DisplayCapabilities,
        controllers: [ConnectedControllerInfo],
        completion: @escaping (DoctorSnapshot) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let snapshot = runDoctor(display: display, controllers: controllers)
            DispatchQueue.main.async {
                completion(snapshot)
            }
        }
    }
}

// MARK: - Sheet shell

struct SystemHealthSheet: View {
    @ObservedObject var vm: DirectMetalViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: SystemHealthTab = .doctor

    // Doctor state
    @State private var doctorSnapshot: DoctorSnapshot?
    @State private var isRunningDoctor: Bool = false

    // Shader cache state
    @State private var cacheSnapshot: ShaderCacheSnapshot?
    @State private var isLoadingCaches: Bool = false
    @State private var isPruningCaches: Bool = false
    @State private var cacheBanner: CacheBannerNotice?

    // Storage footprint state
    @State private var storageReport: StorageFootprintReport?
    @State private var isLoadingStorage: Bool = false

    // Benchmark state
    @State private var benchmarkScorecard: BenchmarkScorecard?
    @State private var isRunningBenchmark: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            Group {
                switch selectedTab {
                case .doctor:
                    SystemDoctorTab(
                        vm: vm,
                        doctorSnapshot: $doctorSnapshot,
                        isRunningDoctor: $isRunningDoctor
                    )
                case .shaderCache:
                    ShaderCacheMaintenanceTab(
                        vm: vm,
                        cacheSnapshot: $cacheSnapshot,
                        isLoadingCaches: $isLoadingCaches,
                        isPruningCaches: $isPruningCaches,
                        cacheBanner: $cacheBanner
                    )
                case .storage:
                    StorageFootprintTab(
                        vm: vm,
                        report: $storageReport,
                        isLoading: $isLoadingStorage
                    )
                case .benchmark:
                    AppleSiliconBenchmarkTab(
                        vm: vm,
                        benchmarkScorecard: $benchmarkScorecard,
                        isRunningBenchmark: $isRunningBenchmark
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            footerBar
        }
        .frame(minWidth: 700, idealWidth: 760, minHeight: 500, idealHeight: 580)
        .onAppear {
            if doctorSnapshot == nil && !isRunningDoctor {
                isRunningDoctor = true
                let display = DisplayCapabilities.current()
                let controllers = ConnectedControllerInfo.snapshot()
                SystemDoctorProbe.runDoctorAsync(display: display, controllers: controllers) { snapshot in
                    self.doctorSnapshot = snapshot
                    self.isRunningDoctor = false
                }
            }
            if cacheSnapshot == nil && !isLoadingCaches {
                isLoadingCaches = true
                ShaderCacheProbe.loadShaderCachesAsync { snap in
                    self.cacheSnapshot = snap
                    self.isLoadingCaches = false
                    self.vm.refreshShaderCache()
                }
            }
        }
    }

    // MARK: Header & footer

    private var headerBar: some View {
        DMSheetHeader(
            title: "System Health & Shader Cache",
            subtitle: "Read-only diagnostics, cache maintenance, storage & benchmarks",
            systemImage: "stethoscope"
        ) {
            Picker("Section", selection: $selectedTab) {
                ForEach(SystemHealthTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 360)
        }
    }

    private var footerBar: some View {
        DMSheetFooter {
            footerStatus
        } trailing: {
            Button("Done") { dismiss() }
                .buttonStyle(DMPrimaryButtonStyle())
                .keyboardShortcut(.cancelAction)
                .disabled(isPruningCaches)
        }
    }

    @ViewBuilder
    private var footerStatus: some View {
        switch selectedTab {
        case .doctor:
            if let snap = doctorSnapshot {
                HStack(spacing: DMSpacing.xs + 2) {
                    DMStatusDot(tone: snap.overallSeverity.tone)
                    Text("v\(snap.appVersion) · \(snap.overallLabel)")
                        .monospacedDigit()
                }
            } else {
                Text("Read-only system health probe — nothing on disk is modified.")
            }
        case .shaderCache:
            Text(LaunchDiagnostics.redactHome(cacheSnapshot?.rootPath ?? RuntimeLauncher.shaderCacheRoot().path))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(DMColor.inkFaint)
                .truncationMode(.middle)
                .textSelection(.enabled)
        case .storage:
            if let rep = storageReport {
                Text("Total \(StorageFootprintAnalyzer.formatBytes(rep.totalBytes)) · Reclaimable \(StorageFootprintAnalyzer.formatBytes(rep.totalReclaimableBytes)) across \(rep.categories.count) categories")
                    .monospacedDigit()
            } else {
                Text("Symlink-safe disk footprint audit across prefixes, caches, backups & runtimes.")
            }
        case .benchmark:
            HStack(spacing: DMSpacing.xs + 2) {
                Image(systemName: "cpu")
                    .foregroundStyle(DMColor.inkFaint)
                Group {
                    if let card = benchmarkScorecard {
                        Text("\(card.gpuName) (\(card.gpuFamily)) · \(String(format: "%.1f", card.workingSetGiB)) GiB UMA · \(card.supportsMetal4 ? "Metal 4" : "Metal 3") · macOS \(card.macosVersion) (\(card.macosBuild))")
                    } else {
                        Text("\(vm.gpuInfo.gpuName) (\(vm.gpuInfo.gpuFamily)) · \(String(format: "%.1f", vm.gpuInfo.workingSetGiB)) GiB UMA · macOS \(vm.gpuInfo.macosVersion) (\(vm.gpuInfo.macosBuild))")
                    }
                }
                .monospacedDigit()
                .truncationMode(.middle)
                .textSelection(.enabled)
            }
        }
    }
}

// MARK: - System Doctor tab

struct SystemDoctorTab: View {
    @ObservedObject var vm: DirectMetalViewModel
    @Binding var doctorSnapshot: DoctorSnapshot?
    @Binding var isRunningDoctor: Bool

    @State private var copiedDiagnostics: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: DMSpacing.md) {
            doctorActionBar
                .padding(.horizontal, DMSpacing.xl - 4)
                .padding(.top, DMSpacing.lg)

            if let snap = doctorSnapshot {
                ScrollView {
                    DMSection(
                        title: "Diagnostics",
                        systemImage: "checklist",
                        caption: "\(snap.checks.count) read-only checks"
                    ) {
                        HStack(spacing: DMSpacing.xs + 2) {
                            DMPill(text: "\(snap.passedCount) OK", tone: snap.passedCount > 0 ? .success : .neutral)
                            if snap.warningCount > 0 {
                                DMPill(text: "\(snap.warningCount) WARN", tone: .warning)
                            }
                            if snap.failureCount > 0 {
                                DMPill(text: "\(snap.failureCount) FAIL", tone: .danger)
                            }
                        }
                    } content: {
                        DMCard(padding: 0) {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(snap.checks.enumerated()), id: \.element.id) { index, item in
                                    DoctorCheckRow(item: item)
                                    if index < snap.checks.count - 1 {
                                        DMHairline().padding(.leading, DMSpacing.lg + 26)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, DMSpacing.xl - 4)
                    .padding(.bottom, DMSpacing.lg)
                }
            } else {
                VStack(spacing: DMSpacing.md) {
                    ProgressView()
                    Text("Running 9-point Apple Silicon, runtime, display & security diagnostics…")
                        .font(DMFont.rowLabel)
                        .foregroundStyle(DMColor.inkMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var doctorActionBar: some View {
        HStack(spacing: DMSpacing.sm) {
            if let snap = doctorSnapshot {
                HStack(spacing: DMSpacing.sm) {
                    Image(systemName: snap.overallSeverity.iconName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(snap.overallSeverity.color)
                    Text(snap.overallLabel)
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(DMColor.ink)
                }
                .padding(.horizontal, DMSpacing.sm + 2)
                .padding(.vertical, DMSpacing.xs + 1)
                .background(snap.overallSeverity.tone.fill, in: RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous)
                        .strokeBorder(snap.overallSeverity.tone.stroke, lineWidth: 1)
                )
            } else if isRunningDoctor {
                HStack(spacing: DMSpacing.xs + 2) {
                    ProgressView().controlSize(.small)
                    Text("Checking system…")
                        .font(DMFont.rowLabel)
                        .foregroundStyle(DMColor.inkMuted)
                }
            }
            Spacer(minLength: DMSpacing.sm)
            Button {
                refreshDoctor()
            } label: {
                if isRunningDoctor {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("Refreshing…")
                    }
                } else {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
            .buttonStyle(DMSecondaryButtonStyle())
            .disabled(isRunningDoctor)
            .help("Re-run all 9 read-only system health diagnostics")

            Button {
                copyDiagnosticsMarkdown()
            } label: {
                Label(
                    copiedDiagnostics ? "Copied Markdown" : "Copy Diagnostics Markdown",
                    systemImage: copiedDiagnostics ? "checkmark" : "doc.on.doc"
                )
            }
            .buttonStyle(DMSecondaryButtonStyle())
            .disabled(doctorSnapshot == nil)
            .help("Copy a GitHub-ready Markdown report with your home path redacted to ~")
        }
    }

    private func refreshDoctor() {
        guard !isRunningDoctor else { return }
        isRunningDoctor = true
        let display = DisplayCapabilities.current()
        let controllers = ConnectedControllerInfo.snapshot()
        SystemDoctorProbe.runDoctorAsync(display: display, controllers: controllers) { snapshot in
            self.doctorSnapshot = snapshot
            self.isRunningDoctor = false
        }
    }

    private func copyDiagnosticsMarkdown() {
        guard let snap = doctorSnapshot else { return }
        let report = snap.markdownReport()
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(report, forType: .string)
        vm.statusMessage = "Copied system diagnostics Markdown (home path redacted to ~)."
        withAnimation { copiedDiagnostics = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation { copiedDiagnostics = false }
        }
    }
}

// MARK: - System Doctor subviews

private struct DoctorCheckRow: View {
    let item: DoctorCheckItem

    var body: some View {
        HStack(alignment: .top, spacing: DMSpacing.md - 2) {
            Image(systemName: item.severity.iconName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(item.severity.color)
                .frame(width: 16, alignment: .center)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: DMSpacing.xxs + 1) {
                HStack(alignment: .firstTextBaseline, spacing: DMSpacing.sm) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DMColor.ink)
                    Spacer(minLength: DMSpacing.sm)
                    DMPill(text: item.severity.tag, tone: item.severity.tone)
                }
                Text(item.summary)
                    .font(DMFont.rowCaption)
                    .monospacedDigit()
                    .foregroundStyle(DMColor.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                if let hint = item.remediation, !hint.isEmpty {
                    HStack(alignment: .top, spacing: DMSpacing.xs + 1) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(DMColor.warning)
                            .padding(.top, 1.5)
                        Text(hint)
                            .font(DMFont.rowCaption)
                            .foregroundStyle(DMColor.warning)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .padding(.top, DMSpacing.xxs)
                }
            }
        }
        .padding(.horizontal, DMSpacing.lg)
        .padding(.vertical, DMSpacing.md - 1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

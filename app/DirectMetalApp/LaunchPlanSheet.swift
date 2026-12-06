import AppKit
import Foundation
import SwiftUI

// Native macOS 15 SwiftUI sheet for previewing GameLaunchPlan dry-run inspections.
// Pure resolver and formatters live in LaunchPlanInspector.swift.

// MARK: - SwiftUI Sheet

struct LaunchPlanSheet: View {
    let entry: GameLibraryEntry
    @ObservedObject var vm: DirectMetalViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var plan: GameLaunchPlan?
    @State private var preflight: PreflightReport?
    @State private var copiedMarkdown = false

    private var liveEntry: GameLibraryEntry {
        vm.library.first(where: { $0.id == entry.id }) ?? entry
    }

    private var activePlan: GameLaunchPlan {
        plan ?? LaunchPlanInspector.inspect(entry: liveEntry, hardware: vm.gpuInfo)
    }

    var body: some View {
        let currentPlan = activePlan
        VStack(alignment: .leading, spacing: 0) {
            DMSheetHeader(
                title: "Launch Plan Inspector",
                subtitle: "Dry-run preview of exactly how DirectMetal will launch this game.",
                systemImage: "doc.text.magnifyingglass"
            ) {
                statusBadge(currentPlan)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: DMSpacing.xl) {
                    identityRow(currentPlan)
                    if let checkReport = preflight {
                        preflightCard(checkReport)
                    }
                    executionCard(currentPlan)
                    framePacingCard(currentPlan)
                    prefixAndCacheCard(currentPlan)
                    sandboxControllerEnvCard(currentPlan)
                    if !currentPlan.warnings.isEmpty {
                        warningsCard(currentPlan)
                    }
                }
                .padding(.horizontal, DMSpacing.xl - 4)
                .padding(.vertical, DMSpacing.lg + 4)
            }

            footerBar(currentPlan)
        }
        .frame(minWidth: 640, idealWidth: 720, minHeight: 480, idealHeight: 560)
        .onAppear {
            refreshPlan()
        }
        .onChange(of: liveEntry) {
            refreshPlan()
        }
    }

    // MARK: Header & footer

    private func identityRow(_ currentPlan: GameLaunchPlan) -> some View {
        HStack(spacing: DMSpacing.md) {
            GameMonogram(title: currentPlan.title, size: 36)

            VStack(alignment: .leading, spacing: DMSpacing.xs) {
                Text(currentPlan.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DMColor.ink)
                    .lineLimit(1)
                HStack(spacing: DMSpacing.xs + 2) {
                    DMPill(text: "Dry-run", systemImage: "eye")
                    ArchPill(architecture: currentPlan.architecture)
                    ForEach(LauncherStyle.apiBadges(for: liveEntry)) { badge in
                        BadgeView(badge: badge)
                    }
                }
            }

            Spacer(minLength: DMSpacing.sm)
        }
    }

    private func statusBadge(_ currentPlan: GameLaunchPlan) -> some View {
        let hasWarnings = !currentPlan.warnings.isEmpty
        let icon = hasWarnings ? "exclamationmark.triangle.fill" : "checkmark.seal.fill"
        let label = hasWarnings
            ? "\(currentPlan.warnings.count) Warning\(currentPlan.warnings.count == 1 ? "" : "s")"
            : "Ready"
        return DMPill(text: label, systemImage: icon, tone: hasWarnings ? .warning : .success)
    }

    private func footerBar(_ currentPlan: GameLaunchPlan) -> some View {
        DMSheetFooter {
            HStack(spacing: DMSpacing.sm) {
                Button {
                    copyMarkdown(currentPlan)
                } label: {
                    Label(
                        copiedMarkdown ? "Copied Markdown" : "Copy Markdown",
                        systemImage: copiedMarkdown ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(DMSecondaryButtonStyle())
                .help("Copy a GitHub-issue-ready Markdown launch plan with home paths redacted")

                Button {
                    refreshPlan()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(DMSecondaryButtonStyle())
                .help("Re-evaluate prefix, warm wineserver, and runtime state")
            }
        } trailing: {
            Button("Done") { dismiss() }
                .buttonStyle(DMPrimaryButtonStyle())
                .keyboardShortcut(.cancelAction)
        }
    }

    // MARK: Plan sections

    private func executionCard(_ currentPlan: GameLaunchPlan) -> some View {
        DMSection("Execution & Graphics Pipeline", systemImage: "cpu") {
            DMFormCard {
                planRow("Executable", value: LaunchDiagnostics.redactHome(currentPlan.exePath), monospaced: true) {
                    statusPill(
                        currentPlan.exeExists ? "Found" : "Missing",
                        tone: currentPlan.exeExists ? .success : .danger
                    )
                }
                planRow("Architecture", value: currentPlan.architecture, monospaced: true)
                planRow(
                    "Detected APIs",
                    value: currentPlan.detectedAPIs.isEmpty
                        ? "Win32 / Auto-detect"
                        : currentPlan.detectedAPIs.joined(separator: ", ")
                )
                planRow("Engine", value: "\(currentPlan.resolvedEngine) (requested: \(currentPlan.requestedEngine))", monospaced: true) {
                    statusPill(
                        currentPlan.resolvedEngine == "unavailable" ? "Unavailable" : "Resolved",
                        tone: currentPlan.resolvedEngine == "unavailable" ? .danger : .accent
                    )
                }
                planRow("Selection Reason", value: currentPlan.engineReason)
                planRow("Graphics Pipeline", value: currentPlan.graphicsPipelineSummary)
                planRow(
                    "Perf / DX9",
                    value: "profile=\(currentPlan.perfProfile) · dx9=\(currentPlan.dx9Backend)",
                    monospaced: true,
                    showsDivider: false
                )
            }
        }
    }

    private func framePacingCard(_ currentPlan: GameLaunchPlan) -> some View {
        DMSection("Frame Pacing & Upscaling", systemImage: "gauge.with.dots.needle.67percent") {
            DMFormCard {
                planRow("Upscaling Plan", value: currentPlan.upscalingPlan)
                planRow(
                    "Detected Upscalers",
                    value: currentPlan.detectedUpscalers.isEmpty
                        ? "None detected"
                        : currentPlan.detectedUpscalers.joined(separator: ", ")
                )
                planRow("FPS Cap", value: currentPlan.fpsCap > 0 ? "\(currentPlan.fpsCap) FPS" : "Uncapped")
                if !currentPlan.fpsCapEnvPreview.isEmpty {
                    DMFieldRow(title: "FPS Cap Environment Preview") {
                        envListBox(currentPlan.fpsCapEnvPreview, redactValues: false)
                    }
                }
                planRow(
                    "Display & HUD",
                    value: "Retina HiDPI: \(currentPlan.retinaEnabled ? "On" : "Off") · Metal Performance HUD: \(currentPlan.hudEnabled ? "On" : "Off")",
                    showsDivider: false
                )
            }
        }
    }

    private func prefixAndCacheCard(_ currentPlan: GameLaunchPlan) -> some View {
        DMSection("Prefix & Shader Cache", systemImage: "externaldrive.badge.timemachine") {
            DMFormCard {
                planRow("Prefix Name", value: currentPlan.prefixName, monospaced: true) {
                    statusPill(
                        currentPlan.prefixExists ? "Exists" : "Will APFS-Clone",
                        tone: currentPlan.prefixExists ? .success : .accent
                    )
                }
                planRow("Prefix Path", value: LaunchDiagnostics.redactHome(currentPlan.prefixPath), monospaced: true)
                planRow(
                    "Wineserver",
                    value: currentPlan.wineserverWarm
                        ? "Warm (persistent wineserver running for instant launch)"
                        : "Cold (will start on launch)"
                ) {
                    statusPill(
                        currentPlan.wineserverWarm ? "Warm" : "Cold",
                        tone: currentPlan.wineserverWarm ? .success : .neutral
                    )
                }
                planRow("Shader Cache Key", value: currentPlan.shaderCacheKey, monospaced: true)
                planRow(
                    "Shader Cache Dir",
                    value: LaunchDiagnostics.redactHome(currentPlan.shaderCacheDir),
                    monospaced: true,
                    showsDivider: false
                ) {
                    statusPill(
                        currentPlan.shaderCacheExists ? "Exists" : "New",
                        tone: currentPlan.shaderCacheExists ? .success : .neutral
                    )
                }
            }
        }
    }

    private func sandboxControllerEnvCard(_ currentPlan: GameLaunchPlan) -> some View {
        let hasBlockedKeys = !currentPlan.blockedCustomEnvKeys.isEmpty
        return DMSection("Sandbox, Controller & Custom Environment", systemImage: "lock.shield") {
            DMFormCard {
                planRow("Sandbox", value: currentPlan.sandboxSummary) {
                    if currentPlan.sandboxEnabled {
                        DMPill(text: "Seatbelt On", systemImage: "lock.fill", tone: .success)
                    } else {
                        statusPill("Off", tone: .neutral)
                    }
                }
                planRow("Controller", value: "\(currentPlan.controllerPreset) · key=\(currentPlan.controllerProfileKey)") {
                    statusPill(
                        currentPlan.controllerHasOverrides ? "Overrides Active" : "Stock",
                        tone: currentPlan.controllerHasOverrides ? .accent : .neutral
                    )
                }
                planRow(
                    "Extra Args",
                    value: currentPlan.extraArgs.isEmpty ? "None" : currentPlan.extraArgs.joined(separator: " "),
                    monospaced: !currentPlan.extraArgs.isEmpty
                )

                DMFieldRow(title: "Sanitized Custom Environment", showsDivider: hasBlockedKeys) {
                    if currentPlan.sanitizedCustomEnv.isEmpty {
                        Text("None")
                            .font(DMFont.rowLabel)
                            .foregroundStyle(DMColor.inkMuted)
                    } else {
                        envListBox(currentPlan.sanitizedCustomEnv, redactValues: true)
                    }
                }

                if hasBlockedKeys {
                    DMFieldRow(
                        title: "Blocked Environment Keys",
                        caption: "Stripped for host isolation",
                        showsDivider: false
                    ) {
                        HStack(spacing: DMSpacing.xs + 2) {
                            Image(systemName: "shield.lefthalf.filled.slash")
                                .font(.caption)
                                .foregroundStyle(DMColor.warning)
                            ForEach(currentPlan.blockedCustomEnvKeys, id: \.self) { key in
                                DMPill(text: key, tone: .warning, monospaced: true)
                            }
                        }
                    }
                }
            }
        }
    }

    private func warningsCard(_ currentPlan: GameLaunchPlan) -> some View {
        DMSection("Warnings (\(currentPlan.warnings.count))", systemImage: "exclamationmark.triangle") {
            DMCard {
                VStack(alignment: .leading, spacing: DMSpacing.sm) {
                    ForEach(Array(currentPlan.warnings.enumerated()), id: \.offset) { index, warning in
                        if index > 0 { DMHairline() }
                        HStack(alignment: .top, spacing: DMSpacing.sm) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(DMColor.warning)
                                .font(.callout)
                                .padding(.top, 1)
                            Text(LaunchDiagnostics.redactHome(warning))
                                .font(DMFont.rowLabel)
                                .foregroundStyle(DMColor.ink)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    // MARK: Row & helper components

    private func planRow<Accessory: View>(
        _ label: String,
        value: String,
        monospaced: Bool = false,
        showsDivider: Bool = true,
        @ViewBuilder accessory: () -> Accessory = { EmptyView() }
    ) -> some View {
        let trailing = accessory()
        return DMKeyValueRow(label: label, showsDivider: showsDivider) {
            HStack(alignment: .firstTextBaseline, spacing: DMSpacing.sm) {
                Text(value)
                    .font(monospaced ? .system(size: 12, design: .monospaced) : DMFont.rowLabel)
                    .monospacedDigit()
                    .foregroundStyle(DMColor.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                trailing
            }
        }
    }

    private func statusPill(_ text: String, tone: DMTone) -> some View {
        DMPill(text: text, tone: tone)
    }

    private func tone(for status: PreflightStatus) -> DMTone {
        switch status {
        case .pass: return .success
        case .warn: return .warning
        case .fail: return .danger
        }
    }

    private func envListBox(_ env: [String: String], redactValues: Bool) -> some View {
        VStack(alignment: .leading, spacing: DMSpacing.xs) {
            ForEach(env.keys.sorted(), id: \.self) { key in
                let rawValue = env[key] ?? ""
                let displayValue = redactValues ? LaunchDiagnostics.redactHome(rawValue) : rawValue
                Text("\(key)=\(displayValue)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(DMColor.ink)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(DMSpacing.sm)
        .background(DMColor.surfaceRaised, in: RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous))
    }

    private func preflightCard(_ report: PreflightReport) -> some View {
        let summary = report.canLaunch
            ? (report.warnCount > 0 ? "Ready (\(report.warnCount) warn)" : "Ready (\(report.passCount)/\(report.checks.count))")
            : "Blocked (\(report.failCount) fail)"
        return DMSection(title: "Pre-Flight Readiness", systemImage: "checklist") {
            DMPill(text: summary, tone: tone(for: report.overallStatus))
        } content: {
            DMCard {
                VStack(alignment: .leading, spacing: DMSpacing.sm) {
                    ForEach(Array(report.checks.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { DMHairline() }
                        preflightRow(item)
                    }
                }
            }
        }
    }

    private func preflightRow(_ item: PreflightCheckItem) -> some View {
        let itemTone = tone(for: item.status)
        let icon: String = {
            switch item.status {
            case .pass: return "checkmark.circle.fill"
            case .warn: return "exclamationmark.triangle.fill"
            case .fail: return "xmark.octagon.fill"
            }
        }()
        return HStack(alignment: .top, spacing: DMSpacing.sm) {
            Image(systemName: icon)
                .foregroundStyle(itemTone.foreground)
                .font(.callout)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: DMSpacing.xxs) {
                HStack(spacing: DMSpacing.xs + 2) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DMColor.ink)
                    statusPill(item.status.displayLabel, tone: itemTone)
                }
                Text(LaunchDiagnostics.redactHome(item.summary))
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if let fix = item.remediation, !fix.isEmpty {
                    Text("Fix: \(LaunchDiagnostics.redactHome(fix))")
                        .font(DMFont.rowCaption)
                        .foregroundStyle(itemTone.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Actions

    private func refreshPlan() {
        plan = LaunchPlanInspector.inspect(entry: liveEntry, hardware: vm.gpuInfo)
        preflight = PreflightChecker.check(entry: liveEntry, hardware: vm.gpuInfo)
    }

    private func copyMarkdown(_ currentPlan: GameLaunchPlan) {
        let md = LaunchPlanInspector.formatMarkdown(currentPlan)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(md, forType: .string)
        vm.statusMessage = "Copied launch plan Markdown for \(currentPlan.title)."
        copiedMarkdown = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            copiedMarkdown = false
        }
    }
}

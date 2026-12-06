import AppKit
import SwiftUI

// "Diagnostics & Storage" inspector tab: last launch diagnostics, shader cache footprint and actions,
// prefix & save quick actions, and the hardware attestation card. Styled by DirectMetalTheme.swift.

struct GameDiagnosticsTab: View {
    @ObservedObject var vm: DirectMetalViewModel
    let entry: GameLibraryEntry

    var body: some View {
        VStack(alignment: .leading, spacing: DMSpacing.xl) {
            LaunchDiagnosticsDrawer(diagnostics: vm.lastLaunches[entry.id]) { vm.copyLaunchReport($0) }
            ShaderCacheCard(vm: vm, entry: entry)
            PrefixAndSavesCard(vm: vm, entry: entry)
            AttestationSecurityCard(vm: vm)
        }
    }
}

// MARK: - Last launch diagnostics

/// "Last Launch" card: outcome summary, expandable redacted field list and a one-click "Copy Report".
struct LaunchDiagnosticsDrawer: View {
    let diagnostics: LaunchDiagnostics?
    let onCopy: @MainActor (LaunchDiagnostics) -> Void
    @State private var expanded = false
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func relative(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f.localizedString(for: date, relativeTo: Date())
    }

    var body: some View {
        DMSection(title: "Last Launch", systemImage: "stethoscope") {
            Button {
                guard let d = diagnostics else { return }
                onCopy(d)
                copied = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    copied = false
                }
            } label: {
                Label(copied ? "Copied" : "Copy Report", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(diagnostics == nil ? DMColor.inkFaint : DMColor.accent)
            .disabled(diagnostics == nil)
            .help("Copy a Markdown launch report to the clipboard for a GitHub issue")
        } content: {
            DMCard {
                if let d = diagnostics {
                    VStack(alignment: .leading, spacing: DMSpacing.md) {
                        HStack(spacing: DMSpacing.sm) {
                            DMStatusDot(tone: d.succeeded ? .success : .warning, size: 7)
                            Text(d.failure == nil ? d.outcomeText : "Launch failed")
                                .font(DMFont.metric)
                            Text(relative(d.startedAt))
                                .font(DMFont.rowCaption)
                                .foregroundStyle(DMColor.inkMuted)
                            Spacer(minLength: DMSpacing.sm)
                            Button(expanded ? "Hide Details" : "Show Details") {
                                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { expanded.toggle() }
                            }
                            .buttonStyle(.borderless)
                            .font(DMFont.rowCaption.weight(.medium))
                            .foregroundStyle(DMColor.accent)
                        }
                        if expanded {
                            VStack(spacing: 0) {
                                ForEach(Array(d.fields.enumerated()), id: \.element.label) { idx, f in
                                    DMKeyValueRow(label: f.label, showsDivider: idx < d.fields.count - 1) {
                                        Text(f.value)
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .foregroundStyle(f.label == "Result" && !d.succeeded ? DMColor.warning : DMColor.ink)
                                            .lineLimit(f.label == "Result" ? 4 : 1)
                                            .truncationMode(.middle)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    }
                } else {
                    Text("Launch this game once to capture the active engine, sandbox state, exit code, timing, prefix, shader cache and controller profile for a one-click bug report.")
                        .font(DMFont.rowCaption)
                        .foregroundStyle(DMColor.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - Shader cache

struct ShaderCacheCard: View {
    @ObservedObject var vm: DirectMetalViewModel
    let entry: GameLibraryEntry

    var body: some View {
        let summary = vm.cacheSummary
        let warm = !entry.buildHash.isEmpty && summary.entries.contains(where: { $0.hasPrefix(entry.buildHash) })
        DMSection(title: "Shader Cache", systemImage: "square.stack.3d.up") {
            if vm.isCacheBusy { ProgressView().controlSize(.mini) }
        } content: {
            DMCard {
                VStack(alignment: .leading, spacing: DMSpacing.md) {
                    HStack(alignment: .firstTextBaseline, spacing: DMSpacing.xl) {
                        metric("Footprint", ByteCountFormatter.string(fromByteCount: Int64(clamping: summary.totalBytes), countStyle: .file))
                        metric("Titles", "\(summary.entryCount)")
                        metric("Files", "\(summary.fileCount)")
                        Spacer(minLength: DMSpacing.sm)
                        HStack(spacing: 6) {
                            DMStatusDot(tone: warm ? .success : .neutral, size: 7)
                            Text(warm ? "Warm for this game" : "Not cached yet")
                                .font(DMFont.rowCaption)
                                .foregroundStyle(DMColor.inkMuted)
                        }
                        .fixedSize()
                    }
                    DMHairline()
                    HStack(spacing: DMSpacing.sm) {
                        Text(LaunchDiagnostics.redactHome(summary.rootPath))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(DMColor.inkFaint)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer(minLength: DMSpacing.sm)
                        Button("Verify…") { vm.openSystemHealth() }
                            .help("Verify cache integrity and maintain caches in System Health (⌘D)")
                        Button("Import…") {
                            vm.importSource = ""
                            vm.showImportSheet = true
                        }
                        .help("Import a shader cache archive or URL")
                        Button("Export…") { vm.exportShaderCache() }
                        Button("Clear", role: .destructive) { vm.clearShaderCache() }
                    }
                    .buttonStyle(DMSecondaryButtonStyle())
                    .disabled(vm.isCacheBusy)
                }
            }
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit()
            Text(label.uppercased()).font(DMFont.eyebrow).tracking(0.6).foregroundStyle(DMColor.inkFaint)
        }
        .fixedSize()
    }
}

// MARK: - Prefix & saves

struct PrefixAndSavesCard: View {
    @ObservedObject var vm: DirectMetalViewModel
    let entry: GameLibraryEntry

    var body: some View {
        let prefixURL = PrefixManager().prefixURL(named: entry.launchPrefixName)
        let exists = FileManager.default.fileExists(atPath: prefixURL.path)
        DMSection("Prefix & Saves", systemImage: "externaldrive") {
            DMCard(padding: 0) {
                VStack(spacing: 0) {
                    VStack(spacing: 0) {
                        DMKeyValueRow(label: "Prefix") {
                            HStack(spacing: DMSpacing.sm) {
                                Text(entry.launchPrefixName).font(DMFont.rowLabel.weight(.medium))
                                DMPill(text: exists ? "APFS clone ready" : "Created on first launch", tone: exists ? .success : .neutral)
                            }
                        }
                        DMKeyValueRow("Location", LaunchDiagnostics.redactHome(prefixURL.path), monospaced: true, showsDivider: false)
                    }
                    .padding(.horizontal, DMSpacing.lg)
                    .padding(.vertical, DMSpacing.xs)
                    DMHairline()
                    HStack(spacing: DMSpacing.sm) {
                        Button("Reveal Prefix") { NSWorkspace.shared.activateFileViewerSelecting([prefixURL]) }
                            .disabled(!exists)
                        Button("Back Up Saves…") {
                            vm.selectedID = entry.id
                            vm.openSaveBackups()
                        }
                        Spacer(minLength: DMSpacing.sm)
                        Button("Launch History…") { vm.openLaunchHistory() }
                        Button("Manage Prefixes…") { vm.openPrefixManager() }
                    }
                    .buttonStyle(DMSecondaryButtonStyle())
                    .padding(DMSpacing.md)
                }
            }
        }
    }
}

// MARK: - Hardware security / attestation card

/// Secure Enclave, SIP/SSV, hardened runtime and App Attest status with a self-verified key id.
struct AttestationSecurityCard: View {
    @ObservedObject var vm: DirectMetalViewModel

    var body: some View {
        DMSection(title: "Hardware Security", systemImage: "lock.shield") {
            HStack(spacing: DMSpacing.sm) {
                if vm.attestationRunning { ProgressView().controlSize(.mini) }
                Button("Run Attestation") { vm.runAttestationCheck() }
                    .buttonStyle(.borderless)
                    .foregroundStyle(vm.attestationRunning ? DMColor.inkFaint : DMColor.accent)
                    .disabled(vm.attestationRunning)
            }
        } content: {
            DMCard {
                if let st = vm.attestationStatus {
                    VStack(alignment: .leading, spacing: DMSpacing.md) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: DMSpacing.sm)], spacing: DMSpacing.sm) {
                            StatusPill(title: "Secure Enclave", value: st.secureEnclaveAvailable ? "Active" : "Unavailable", ok: st.secureEnclaveAvailable)
                            StatusPill(title: "SIP", value: st.sipEnabled ? "Enabled" : "Disabled", ok: st.sipEnabled)
                            StatusPill(title: "SSV", value: st.ssvSealed ? "Sealed" : "Open", ok: st.ssvSealed)
                            StatusPill(title: "Hardened Runtime", value: st.hardenedRuntime ? "On" : "Off", ok: st.hardenedRuntime)
                            StatusPill(
                                title: "DCAppAttest",
                                value: st.appAttestProvisioned ? "Provisioned" : (st.dcAppAttestSupported ? "OS Ready (Dev ID)" : "Unsupported"),
                                ok: st.dcAppAttestSupported
                            )
                            StatusPill(title: "DCDevice", value: st.dcDeviceSupported ? "Supported" : "Unsupported", ok: st.dcDeviceSupported)
                        }
                        VStack(spacing: 0) {
                            DMKeyValueRow(label: "Key ID (SHA-256)") {
                                HStack(spacing: DMSpacing.sm) {
                                    DMValueText(text: vm.attestationKeyId.isEmpty ? "—" : vm.attestationKeyId, monospaced: true)
                                    DMPill(text: vm.attestationVerified ? "Self-verified" : "Pending",
                                           tone: vm.attestationVerified ? .success : .warning)
                                }
                            }
                            DMKeyValueRow("Code Signing Flags",
                                          "\(st.csStatusFlagsHex)  valid=\(st.csValid ? "1" : "0") runtime=\(st.csRuntime ? "1" : "0") debugged=\(st.csDebugged ? "1" : "0")",
                                          monospaced: true, showsDivider: false)
                        }
                    }
                } else {
                    HStack(spacing: DMSpacing.sm) {
                        ProgressView().controlSize(.small)
                        Text("Collecting hardware attestation telemetry…")
                            .font(DMFont.rowCaption)
                            .foregroundStyle(DMColor.inkMuted)
                    }
                }
            }
        }
    }
}

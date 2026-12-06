import AppKit
import SwiftUI

// Feedback surfaces: floating glass toast, library-sync skeleton grid, failed-launch Recovery Card and the hero's
// live "Now Playing" pill. Built from macOS 15 materials + specular rims (no macOS 26-only APIs).
// State: DirectMetalStorefrontSync.swift · Tokens & motion: DirectMetalTheme.swift

// MARK: - Glass toast

/// Translucent floating pill anchored bottom-centre above the status bar. Click to dismiss.
struct DMToastBanner: View {
    let toast: DMToast
    let onDismiss: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = Capsule(style: .continuous)
        Button(action: onDismiss) {
            HStack(spacing: DMSpacing.sm) {
                Image(systemName: toast.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(toast.tone == .neutral ? DMColor.ink : toast.tone.foreground)
                    .symbolRenderingMode(.hierarchical)
                    .symbolEffect(.bounce, value: toast.id)
                Text(toast.message)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(DMColor.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, DMSpacing.lg)
            .padding(.vertical, DMSpacing.sm + 1)
            .background(.regularMaterial, in: shape)
            .overlay(shape.strokeBorder(DMColor.hairline, lineWidth: 1))
            .dmSpecularRim(shape)
            .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
            .scaleEffect(hovering ? 1.015 : 1)
            .animation(DMMotion.snappy, value: hovering)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .frame(maxWidth: 520)
        .help("Click to dismiss")
        .accessibilityElement(children: .combine)
        .accessibilityLabel(toast.message)
        .accessibilityHint("Dismisses this notification")
        .accessibilityAddTraits(.isStaticText)
    }
}

/// Hosts the current toast with a spring entrance / exit (opacity-only under Reduce Motion).
struct DMToastHost: View {
    @ObservedObject var vm: DirectMetalViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let toast = vm.toast {
                DMToastBanner(toast: toast) { vm.dismissToast(id: toast.id) }
                    .id(toast.id)
                    .transition(reduceMotion
                                ? .opacity
                                : .asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity)
                                                .combined(with: .scale(scale: 0.94)),
                                              removal: .opacity.combined(with: .scale(scale: 0.97))))
            }
        }
        .padding(.bottom, DMSpacing.lg)
        .padding(.horizontal, DMSpacing.xl)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : DMMotion.smooth, value: vm.toast?.id)
    }
}

// MARK: - Library sync skeleton

/// First-launch placeholder while the library scan runs: six shimmering frosted poster cards and a pill.
struct LibrarySyncSkeletonView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let columns: [GridItem] = [
        GridItem(.adaptive(minimum: 220, maximum: 290), spacing: DMSpacing.lg),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DMSpacing.lg) {
                HStack(alignment: .center, spacing: DMSpacing.md) {
                    Text("All Games")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(DMColor.ink)
                    Spacer(minLength: DMSpacing.sm)
                    syncPill
                }
                LazyVGrid(columns: Self.columns, spacing: DMSpacing.lg + 2) {
                    ForEach(0..<6, id: \.self) { index in
                        SkeletonPosterCard()
                            .opacity(1 - Double(index) * 0.08)
                    }
                }
                .dmShimmer()
            }
            .padding(DMSpacing.xl)
        }
        .scrollDisabled(true)
        .navigationTitle("All Games")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Syncing your library")
    }

    private var syncPill: some View {
        let shape = Capsule(style: .continuous)
        return HStack(spacing: 6) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(DMColor.accent)
                .symbolEffect(.rotate, options: .repeating, isActive: !reduceMotion)
            Text("Syncing your library…")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DMColor.inkMuted)
        }
        .padding(.horizontal, DMSpacing.md)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: shape)
        .overlay(shape.strokeBorder(DMColor.hairline, lineWidth: 1))
        .dmSpecularRim(shape)
    }
}

private struct SkeletonPosterCard: View {
    var body: some View {
        let outer = DMRadius.lg - 2
        let shape = RoundedRectangle(cornerRadius: outer, style: .continuous)
        let bar = RoundedRectangle(cornerRadius: DMRadius.xs, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(DMColor.surfaceRaised)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
            VStack(alignment: .leading, spacing: 7) {
                bar.fill(DMColor.surfaceRaised).frame(width: 128, height: 10)
                bar.fill(DMColor.surface).frame(width: 84, height: 8)
            }
            .padding(.horizontal, DMSpacing.md)
            .padding(.vertical, DMSpacing.md)
        }
        .background(DMColor.surface)
        .clipShape(shape)
        .overlay(shape.strokeBorder(DMColor.hairline, lineWidth: 1))
    }
}

// MARK: - Recovery card

/// Calm, dismissible card shown on the Game Page when the most recent launch failed.
struct LaunchRecoveryCard: View {
    @ObservedObject var vm: DirectMetalViewModel
    let entry: GameLibraryEntry
    let diagnostics: LaunchDiagnostics

    private var detail: String {
        if let failure = diagnostics.failure, !failure.isEmpty {
            return "DirectMetal couldn’t start the game. Crash Triage explains what went wrong."
        }
        let code = diagnostics.exitCode.map { " (exit code \($0))" } ?? ""
        return "The game stopped after \(Int(diagnostics.elapsedSeconds.rounded())) s\(code). "
            + "Crash Triage can pinpoint the cause, or retry with safer settings."
    }

    var body: some View {
        let radius = DMRadius.lg
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        HStack(alignment: .top, spacing: DMSpacing.md) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DMColor.warning)
                .symbolRenderingMode(.hierarchical)
                .frame(width: 32, height: 32)
                .background(DMTone.warning.fill,
                            in: RoundedRectangle(cornerRadius: DMRadius.concentric(outer: radius, inset: DMSpacing.lg - 2),
                                                 style: .continuous))
            VStack(alignment: .leading, spacing: DMSpacing.sm) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(entry.title) closed unexpectedly")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(DMColor.ink)
                        .lineLimit(2)
                    Text(detail)
                        .font(DMFont.rowCaption)
                        .foregroundStyle(DMColor.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: DMSpacing.sm) {
                    Button {
                        vm.retryInSafeMode(entry)
                    } label: {
                        Label("Try Safe Mode (Balanced)", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(DMPrimaryButtonStyle())
                    .disabled(vm.isRunning || vm.runtimePaths == nil)
                    .help("Switch to the Balanced preset and launch again")
                    Button {
                        vm.openLogTriage()
                    } label: {
                        Label("View Crash Triage", systemImage: "stethoscope")
                    }
                    .buttonStyle(DMSecondaryButtonStyle())
                    .help("Open the launch log crash triage (⇧⌘L)")
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
            Button {
                vm.dismissRecovery(for: entry.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(DMColor.inkFaint)
            .help("Dismiss")
            .accessibilityLabel("Dismiss crash notice")
        }
        .padding(DMSpacing.lg - 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DMTone.warning.fill.opacity(0.6), in: shape)
        .overlay(shape.strokeBorder(DMTone.warning.stroke, lineWidth: 1))
        .dmSpecularRim(shape)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Now Playing pill

/// Live hero pill while a game is launching or running.
struct NowPlayingPill: View {
    var body: some View {
        let shape = Capsule(style: .continuous)
        HStack(spacing: 6) {
            DMLiveDot(size: 7)
            Text("Now Playing")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(DMColor.success)
        }
        .padding(.horizontal, DMSpacing.sm + 1)
        .padding(.vertical, 3)
        .background(DMTone.success.fill, in: shape)
        .overlay(shape.strokeBorder(DMTone.success.stroke, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Now playing")
    }
}

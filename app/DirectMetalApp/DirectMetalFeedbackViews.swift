import SwiftUI

// Transient feedback and recovery surfaces with Trazo hand-drawn stickers and pastel glass craft:
// - DMToastBanner: floating frosted glass pill at bottom-center
// - LibrarySyncSkeletonView: pastel shimmer skeleton shown during initial library scan
// - LaunchRecoveryCard: calm recovery card surfaced on the Game Page after a failed launch

// MARK: - Floating Glass Toast

struct DMToastBanner: View {
    let toast: DMToast
    let onDismiss: () -> Void
    var onAction: (() -> Void)? = nil
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var sticker: TrazoSticker {
        let lower = toast.message.lowercased()
        if lower.contains("favorite") || lower.contains("pinned") { return .heartBurst }
        if lower.contains("new game") || lower.contains("synced") || lower.contains("connected") { return .partyPopper }
        if lower.contains("shortcut") { return .sparkleFour }
        return toast.tone.trazoSticker
    }

    var body: some View {
        let shape = Capsule(style: .continuous)
        HStack(spacing: DMSpacing.sm + 2) {
            Button(action: onDismiss) {
                HStack(spacing: DMSpacing.sm + 1) {
                    TrazoStickerView(sticker: sticker, size: 19)
                    Text(toast.message)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DMColor.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let actionLabel = toast.actionLabel, let onAction {
                Button(action: onAction) {
                    Text(actionLabel)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DMColor.ctaInk)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(DMColor.ctaFill, in: Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, DMSpacing.lg)
        .padding(.trailing, toast.actionLabel == nil ? DMSpacing.lg : 8)
        .padding(.vertical, 8)
        .frame(maxWidth: 520)
        .background(.regularMaterial, in: shape)
        .background(toast.tone.fill.opacity(0.45), in: shape)
        .overlay(DMSpecularCapsuleRim(emphasized: hovering))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
        .scaleEffect(hovering && !reduceMotion ? 1.015 : 1)
        .animation(reduceMotion ? nil : DMMotion.snappy, value: hovering)
        .onHover { hovering = $0 }
        .help("Click to dismiss")
        .accessibilityLabel(toast.message)
    }
}

// MARK: - Shimmer Sync Skeleton

struct LibrarySyncSkeletonView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let gridColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 255, maximum: 320), spacing: 20),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DMSpacing.xl) {
                HStack(alignment: .center, spacing: DMSpacing.md) {
                    HStack(spacing: 10) {
                        TrazoStickerView(sticker: .loopArrowOrange, size: 28)
                        Text("Your Games")
                            .font(DMFont.pageTitle)
                            .foregroundStyle(DMColor.ink)
                    }
                    Spacer(minLength: DMSpacing.sm)
                    HStack(spacing: DMSpacing.sm) {
                        Image(systemName: "arrow.trianglehead.2.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(DMColor.accent)
                            .symbolEffect(.rotate, isActive: !reduceMotion)
                        Text("Syncing your library…")
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(DMColor.inkMuted)
                    }
                    .padding(.horizontal, DMSpacing.md)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                    .overlay(DMSpecularCapsuleRim())
                }

                LazyVGrid(columns: Self.gridColumns, spacing: 20) {
                    ForEach(0..<6, id: \.self) { idx in
                        SkeletonWideCard(pastel: DMPastel.allCases[idx % DMPastel.allCases.count])
                    }
                }
            }
            .padding(.horizontal, DMSpacing.gutter)
            .padding(.vertical, DMSpacing.lg)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SkeletonWideCard: View {
    let pastel: DMPastel

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DMRadius.container, style: .continuous)
        ZStack(alignment: .bottomLeading) {
            pastel.fill.opacity(0.45)
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: DMRadius.inner, style: .continuous)
                    .fill(DMColor.surfaceRaised)
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 6) {
                    Capsule().fill(DMColor.surfaceRaised).frame(width: 118, height: 11)
                    Capsule().fill(DMColor.surfaceRaised.opacity(0.7)).frame(width: 76, height: 9)
                }
                Spacer()
            }
            .padding(14)
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fill)
        .frame(minHeight: 164)
        .clipShape(shape)
        .dmShimmer()
        .overlay(shape.strokeBorder(DMColor.hairline, lineWidth: 1))
    }
}

// MARK: - Friendly Crash Recovery Card

struct LaunchRecoveryCard: View {
    @ObservedObject var vm: DirectMetalViewModel
    let entry: GameLibraryEntry
    let diagnostics: LaunchDiagnostics

    private var summary: String {
        if let code = diagnostics.exitCode, code != 0 {
            return "Exited with code \(code). Try Safe Mode or open Crash Triage to see what happened."
        }
        return "DirectMetal couldn't start the game. Crash Triage explains what went wrong."
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DMRadius.container, style: .continuous)
        HStack(alignment: .top, spacing: DMSpacing.md + 2) {
            TrazoStickerBadge(sticker: .exclamationMark, pastel: .butter, size: 42)
            VStack(alignment: .leading, spacing: DMSpacing.sm) {
                HStack(alignment: .firstTextBaseline, spacing: DMSpacing.sm) {
                    Text("\(entry.title) closed unexpectedly")
                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                        .foregroundStyle(DMColor.ink)
                    Spacer(minLength: DMSpacing.sm)
                    Button {
                        vm.dismissRecovery(for: entry.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .semibold))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(DMColor.inkMuted)
                    .help("Dismiss")
                }
                Text(summary)
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: DMSpacing.sm) {
                    Button {
                        vm.retryInSafeMode(entry)
                    } label: {
                        Label("Try Safe Mode (Balanced)", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(DMPrimaryButtonStyle())
                    .disabled(vm.isRunning || vm.runtimePaths == nil)

                    Button {
                        vm.openLogTriage()
                    } label: {
                        Label("View Crash Triage", systemImage: "stethoscope")
                    }
                    .buttonStyle(DMSecondaryButtonStyle())
                }
                .padding(.top, 2)
            }
        }
        .padding(DMSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DMPastel.butter.fill, in: shape)
        .overlay(shape.strokeBorder(DMPastel.butter.border, lineWidth: 1))
    }
}

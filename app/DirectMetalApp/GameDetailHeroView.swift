import AppKit
import SwiftUI

// Atmospheric game hero stage for GameDetailView: cover-art anchor over a desaturated, scrimmed backdrop,
// crisp title + quiet metadata, and a clear action hierarchy (Play, one secondary, one overflow menu).

struct GameDetailHero: View {
    @ObservedObject var vm: DirectMetalViewModel
    let entry: GameLibraryEntry
    /// Runs the executable drift check (shown in the Environment & Mods tab).
    let onVerify: () -> Void

    @State private var showRename = false
    @State private var renameDraft = ""

    private var isRunningThis: Bool { vm.runningGameID == entry.id }

    var body: some View {
        let e = entry
        let shape = RoundedRectangle(cornerRadius: DMRadius.lg, style: .continuous)
        HStack(alignment: .top, spacing: DMSpacing.xl - 4) {
            GameArtworkView(entry: e, style: .banner, size: 92, wideWidth: 196)
                .shadow(color: .black.opacity(0.22), radius: 12, y: 5)
            VStack(alignment: .leading, spacing: DMSpacing.sm + 2) {
                VStack(alignment: .leading, spacing: DMSpacing.xs) {
                    Text(eyebrow(e))
                        .font(DMFont.eyebrow)
                        .tracking(0.9)
                        .foregroundStyle(DMColor.inkMuted)
                        .lineLimit(1)
                    titleRow(e)
                    metadataRow(e)
                }
                if e.profileID != nil {
                    profileRow(e)
                }
                actionRow(e)
                    .padding(.top, DMSpacing.xs)
                statusHint
            }
            Spacer(minLength: 0)
        }
        .padding(DMSpacing.xl - 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { HeroBackdrop(entry: e) }
        .clipShape(shape)
        .overlay(shape.strokeBorder(DMColor.hairline, lineWidth: 1))
        .alert("Rename Game", isPresented: $showRename) {
            TextField("Title", text: $renameDraft)
            Button("Rename") { commitRename() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Changes the display name only. Files, prefix and settings stay as they are.")
        }
    }

    // MARK: Text

    private func eyebrow(_ e: GameLibraryEntry) -> String {
        var parts: [String] = [StorePill.info(e.storeSource)?.label ?? "Windows"]
        if e.architecture != "unknown" { parts.append(e.architecture) }
        let apis = LauncherStyle.apiBadges(for: e).map(\.text).filter { $0 != "MetalFX" }
        if !apis.isEmpty { parts.append(apis.joined(separator: " / ")) }
        return parts.joined(separator: "  ·  ").uppercased()
    }

    private func titleRow(_ e: GameLibraryEntry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DMSpacing.sm + 2) {
            Text(e.title)
                .font(DMFont.heroTitle)
                .foregroundStyle(DMColor.ink)
                .lineLimit(2)
                .textSelection(.enabled)
            Button {
                vm.toggleFavorite(e)
            } label: {
                Image(systemName: e.isFavorite ? "star.fill" : "star")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(e.isFavorite ? DMColor.ink : DMColor.inkFaint)
            }
            .buttonStyle(.plain)
            .help(e.isFavorite ? "Remove from Favorites" : "Pin to Favorites")
            .accessibilityLabel(e.isFavorite ? "Remove \(e.title) from Favorites" : "Pin \(e.title) to Favorites")
        }
    }

    private func metadataRow(_ e: GameLibraryEntry) -> some View {
        HStack(spacing: DMSpacing.lg) {
            if let pt = LauncherStyle.playtimeText(e.totalPlaySeconds) {
                Label(pt, systemImage: "timer")
            }
            Label(LauncherStyle.lastPlayedText(e.lastPlayedUtc), systemImage: "clock")
            Label("\(e.playCount) play\(e.playCount == 1 ? "" : "s")", systemImage: "play.circle")
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .foregroundStyle(DMColor.inkMuted)
        .labelStyle(DMQuietLabelStyle())
        .lineLimit(1)
    }

    private func profileRow(_ e: GameLibraryEntry) -> some View {
        let profile = vm.profile(for: e)
        let verified = profile?.isVerified ?? false
        return HStack(spacing: DMSpacing.sm) {
            DMPill(text: verified ? "Verified profile" : "Community profile",
                   systemImage: verified ? "checkmark.seal.fill" : "person.2",
                   tone: verified ? .success : .neutral)
            if let profile {
                Text(profile.verificationLabel)
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkMuted)
                    .lineLimit(1)
            }
        }
        .help(e.profileNote ?? "Settings seeded from the community game profile database")
    }

    // MARK: Actions

    private func actionRow(_ e: GameLibraryEntry) -> some View {
        HStack(spacing: DMSpacing.sm) {
            Button {
                vm.play(e)
            } label: {
                HStack(spacing: 7) {
                    if isRunningThis {
                        ProgressView().controlSize(.small).tint(DMColor.ctaInk)
                    } else {
                        Image(systemName: "play.fill").font(.system(size: 12, weight: .bold))
                    }
                    Text(isRunningThis ? "Running…" : "Play")
                }
                .frame(minWidth: 88)
            }
            .buttonStyle(DMPrimaryButtonStyle(large: true))
            .disabled(vm.isRunning || vm.runtimePaths == nil)
            .help(isRunningThis ? "\(e.title) is running" : "Play \(e.title) (⌘↩)")

            Button {
                vm.selectedID = e.id
                vm.openLaunchPlan()
            } label: {
                Label("Launch Plan", systemImage: "list.bullet.rectangle")
            }
            .buttonStyle(DMSecondaryButtonStyle(large: true))
            .help("Dry-run the resolved launch: engine, environment, prefix and DLL overrides (⇧⌘I)")

            overflowMenu(e)
        }
    }

    private func overflowMenu(_ e: GameLibraryEntry) -> some View {
        Menu {
            Button {
                renameDraft = e.title
                showRename = true
            } label: { Label("Rename…", systemImage: "pencil") }
            Button { vm.revealInFinder(e) } label: { Label("Reveal in Finder", systemImage: "folder") }
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(e.exePath, forType: .string)
                vm.statusMessage = "Copied the executable path for \(e.title)."
            } label: { Label("Copy Executable Path", systemImage: "doc.on.doc") }
            Divider()
            Button { vm.createGameShortcut(e) } label: { Label("Create .app Shortcut", systemImage: "arrow.up.forward.app") }
            Button {
                vm.selectedID = e.id
                vm.openSaveBackups()
            } label: { Label("Back Up Saves…", systemImage: "externaldrive.badge.checkmark") }
            Divider()
            Button { onVerify() } label: { Label("Verify Executable", systemImage: "checkmark.shield") }
            Button { vm.reinspect(e) } label: { Label("Re-inspect Executable", systemImage: "doc.viewfinder") }
            Divider()
            Button(role: .destructive) {
                vm.selectedID = e.id
                vm.showRemoveConfirm = true
            } label: { Label("Remove from Library…", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 34, height: 34)
        .background(DMColor.surface, in: Circle())
        .overlay(Circle().strokeBorder(DMColor.hairline, lineWidth: 1).allowsHitTesting(false))
        .help("More actions")
        .accessibilityLabel("More actions for \(e.title)")
    }

    @ViewBuilder
    private var statusHint: some View {
        Group {
            if vm.runtimePaths == nil {
                Label("Install the runtime to play", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(DMColor.danger)
            } else if vm.isRunning && !isRunningThis {
                Text("Another game is running")
                    .foregroundStyle(DMColor.inkMuted)
            } else if !isRunningThis {
                Text("⌘↩ to play")
                    .foregroundStyle(DMColor.inkFaint)
            }
        }
        .font(DMFont.rowCaption)
        .labelStyle(DMQuietLabelStyle())
    }

    private func commitRename() {
        let name = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != entry.title else { return }
        let old = entry.title
        vm.update(entry.id) { $0.title = name }
        vm.statusMessage = "Renamed \(old) to \(name)."
    }
}

// MARK: - Backdrop

/// Desaturated, blurred artwork under a canvas-coloured scrim: atmosphere without sacrificing text contrast
/// (the scrim is the window background colour itself, so contrast holds in Light and Dark Mode).
private struct HeroBackdrop: View {
    let entry: GameLibraryEntry
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            DMColor.surface
            ArtworkImageReader(entry: entry, style: .banner) { image in
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .saturation(0.32)
                        .blur(radius: 48, opaque: true)
                        .scaleEffect(1.3)
                        .opacity(colorScheme == .dark ? 0.52 : 0.28)
                }
            }
            LinearGradient(
                colors: [
                    DMColor.canvas.opacity(colorScheme == .dark ? 0.93 : 0.96),
                    DMColor.canvas.opacity(colorScheme == .dark ? 0.80 : 0.88),
                    DMColor.canvas.opacity(colorScheme == .dark ? 0.64 : 0.78),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Icon + title with a tight, quiet icon (used for metadata rows and hints).
struct DMQuietLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(DMColor.inkFaint)
            configuration.title
        }
    }
}

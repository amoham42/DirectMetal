import AppKit
import SwiftUI

// Atmospheric game hero stage for GameDetailView: cover-art anchor over a desaturated, scrimmed backdrop,
// storefront eyebrow, crisp title + playtime, a readiness pill and one Play CTA with a single More menu.

struct GameDetailHero: View {
    @ObservedObject var vm: DirectMetalViewModel
    let entry: GameLibraryEntry

    @State private var showRename = false
    @State private var renameDraft = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isRunningThis: Bool { vm.runningGameID == entry.id }

    var body: some View {
        let e = entry
        let shape = RoundedRectangle(cornerRadius: DMRadius.lg, style: .continuous)
        HStack(alignment: .top, spacing: DMSpacing.xl - 4) {
            GameArtworkView(entry: e, style: .banner, size: 92, wideWidth: 196)
                .shadow(color: .black.opacity(0.22), radius: 12, y: 5)
            VStack(alignment: .leading, spacing: DMSpacing.sm + 2) {
                VStack(alignment: .leading, spacing: DMSpacing.xs) {
                    Text(Self.eyebrow(for: e))
                        .font(DMFont.eyebrow)
                        .tracking(0.9)
                        .foregroundStyle(DMColor.inkMuted)
                        .lineLimit(1)
                    titleRow(e)
                    metadataRow(e)
                }
                ZStack(alignment: .leading) {
                    if isRunningThis {
                        NowPlayingPill()
                            .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .leading)))
                    } else {
                        statusPill(e)
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : DMMotion.smooth, value: isRunningThis)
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
        .dmSpecularRim(shape)
        .alert("Rename Game", isPresented: $showRename) {
            TextField("Title", text: $renameDraft)
            Button("Rename") { commitRename() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Changes the display name only. Your game files and settings stay as they are.")
        }
    }

    // MARK: Text

    /// Human storefront label only (`STEAM`, `EPIC GAMES`, … or `LOCAL GAME`); never architecture or API tags.
    static func eyebrow(for e: GameLibraryEntry) -> String {
        (StorefrontKind(storeSource: e.storeSource)?.displayName ?? "Local Game").uppercased()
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
                    .symbolEffect(.bounce, value: e.isFavorite)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .help(e.isFavorite ? "Remove from Favorites" : "Add to Favorites")
            .accessibilityLabel(e.isFavorite ? "Remove \(e.title) from Favorites" : "Add \(e.title) to Favorites")
        }
    }

    private func metadataRow(_ e: GameLibraryEntry) -> some View {
        HStack(spacing: DMSpacing.lg) {
            if let pt = LauncherStyle.playtimeText(e.totalPlaySeconds) {
                Label(pt, systemImage: "timer")
            }
            Label(LauncherStyle.lastPlayedText(e.lastPlayedUtc), systemImage: "clock")
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .foregroundStyle(DMColor.inkMuted)
        .labelStyle(DMQuietLabelStyle())
        .lineLimit(1)
    }

    /// Reassuring readiness pill: matched profile → optimized; otherwise ready (or runtime needed).
    @ViewBuilder
    private func statusPill(_ e: GameLibraryEntry) -> some View {
        let (text, tone): (String, DMTone) = {
            if vm.runtimePaths == nil { return ("Setup needed", .warning) }
            if e.profileID != nil { return ("Optimized for Apple Silicon", .success) }
            return ("Ready to Play", .success)
        }()
        HStack(spacing: 6) {
            DMStatusDot(tone: tone)
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(tone.foreground)
        }
        .padding(.horizontal, DMSpacing.sm + 1)
        .padding(.vertical, 3)
        .background(tone.fill, in: Capsule())
        .overlay(Capsule().strokeBorder(tone.stroke, lineWidth: 1))
        .help(e.profileNote ?? (e.profileID != nil
                                ? "Tuned with a tested profile for this game"
                                : "DirectMetal picks the best settings for your Mac automatically"))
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
                .frame(minWidth: 96)
            }
            .buttonStyle(DMPrimaryButtonStyle(large: true))
            .disabled(vm.isRunning || vm.runtimePaths == nil)
            .help(isRunningThis ? "\(e.title) is running" : "Play \(e.title) (⌘↩)")

            overflowMenu(e)
        }
    }

    private func overflowMenu(_ e: GameLibraryEntry) -> some View {
        Menu {
            Button {
                renameDraft = e.title
                showRename = true
            } label: { Label("Rename…", systemImage: "pencil") }
            Menu {
                if vm.collections.isEmpty {
                    Text("No collections yet")
                } else {
                    ForEach(vm.collections) { col in
                        Button {
                            vm.toggleGame(e, inCollection: col.id)
                        } label: {
                            Label(col.name, systemImage: col.gameIDs.contains(e.id) ? "checkmark.circle.fill" : col.symbolName)
                        }
                    }
                }
                Divider()
                Button("Manage Collections…") { vm.openCollectionsManager() }
            } label: { Label("Add to Collection", systemImage: "folder") }
            Divider()
            Button {
                vm.selectedID = e.id
                vm.openSaveBackups()
            } label: { Label("Back Up Saves…", systemImage: "externaldrive.badge.checkmark") }
            Button { vm.createGameShortcut(e) } label: { Label("Create Dock Shortcut", systemImage: "arrow.up.forward.app") }
            Button { vm.revealInFinder(e) } label: { Label("Reveal in Finder", systemImage: "folder") }
            Divider()
            Button {
                vm.selectedID = e.id
                vm.openLaunchPlan()
            } label: { Label("Inspect Launch Plan…", systemImage: "list.bullet.rectangle") }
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
        .help("More")
        .accessibilityLabel("More actions for \(e.title)")
    }

    @ViewBuilder
    private var statusHint: some View {
        Group {
            if vm.runtimePaths == nil {
                Label("Finish setup above to play", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(DMColor.warning)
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
        vm.showToast("Renamed to \(name)", systemImage: "pencil.circle.fill", tone: .neutral)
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

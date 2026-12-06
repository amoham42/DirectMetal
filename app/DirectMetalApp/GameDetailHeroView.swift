import AppKit
import SwiftUI

// Apple Games full-bleed Game Detail Hero: bleeds edge-to-edge under the floating Liquid Glass
// Back button & tab bar, displaying the real game squircle icon, bold title, status badge,
// Play CTA and circular glass Favorite / More controls.

struct GameDetailHero: View {
    @ObservedObject var vm: DirectMetalViewModel
    let entry: GameLibraryEntry

    @State private var showRename = false
    @State private var renameDraft = ""

    private var isRunningThis: Bool { vm.runningGameID == entry.id }

    var body: some View {
        let e = entry
        ZStack(alignment: .bottomLeading) {
            CinematicGameBackdrop(entry: e, isHero: true)

            HStack(alignment: .bottom, spacing: 22) {
                GameArtworkView(entry: e, style: .icon, size: 84)
                    .shadow(color: .black.opacity(0.24), radius: 14, y: 6)

                VStack(alignment: .leading, spacing: 8) {
                    Text(storeEyebrow(e))
                        .font(DMFont.eyebrow)
                        .tracking(1.0)
                        .foregroundStyle(DMColor.inkMuted)
                    Text(e.title)
                        .font(DMFont.heroTitle)
                        .foregroundStyle(DMColor.ink)
                        .lineLimit(2)
                        .textSelection(.enabled)
                    HStack(spacing: 10) {
                        statusBadge(e)
                        if let pt = LauncherStyle.playtimeText(e.totalPlaySeconds) {
                            Text(pt).font(.system(size: 12.5, weight: .medium)).foregroundStyle(DMColor.inkMuted)
                        }
                        if e.lastPlayedUtc != nil {
                            Text("· \(LauncherStyle.lastPlayedText(e.lastPlayedUtc))")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(DMColor.inkMuted)
                        }
                    }
                    actionRow(e)
                        .padding(.top, 6)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DMSpacing.gutter)
            .padding(.bottom, 26)
            .frame(maxWidth: DMLayout.contentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(height: 300)
        .frame(maxWidth: .infinity)
        .alert("Rename Game", isPresented: $showRename) {
            TextField("Title", text: $renameDraft)
            Button("Rename") { commitRename() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Changes the display name only. Files and settings stay as they are.")
        }
    }

    private func storeEyebrow(_ e: GameLibraryEntry) -> String {
        if let kind = StorefrontKind(storeSource: e.storeSource) {
            return kind.displayName.uppercased()
        }
        return "LOCAL GAME"
    }

    private func statusBadge(_ e: GameLibraryEntry) -> some View {
        let hasProfile = e.profileID != nil
        let label = isRunningThis ? "Now Playing" : (hasProfile ? "Optimized for Apple Silicon" : "Ready to Play")
        return HStack(spacing: 6) {
            DMStatusDot(tone: .success, size: 6.5, pulsing: isRunningThis)
            Text(label)
                .font(DMFont.pill)
                .foregroundStyle(DMPastel.mint.ink)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(DMPastel.mint.fill, in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(DMPastel.mint.border, lineWidth: 1))
    }

    private func actionRow(_ e: GameLibraryEntry) -> some View {
        HStack(spacing: 10) {
            Button { vm.play(e) } label: {
                HStack(spacing: 7) {
                    if isRunningThis {
                        ProgressView().controlSize(.small).tint(DMColor.ctaInk)
                    } else {
                        Image(systemName: "play.fill").font(.system(size: 12, weight: .bold))
                    }
                    Text(isRunningThis ? "Playing…" : "Play")
                }
                .frame(minWidth: 96)
            }
            .buttonStyle(DMPrimaryButtonStyle(large: true))
            .disabled(vm.isRunning || vm.runtimePaths == nil)
            .help(isRunningThis ? "\(e.title) is running" : "Play \(e.title) (⌘↩)")

            Button { vm.toggleFavorite(e) } label: {
                Image(systemName: e.isFavorite ? "star.fill" : "star")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(e.isFavorite ? DMPastel.butter.ink : DMColor.ink)
                    .symbolEffect(.bounce, value: e.isFavorite)
                    .frame(width: 38, height: 38)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(LinearGradient(colors: [DMColor.specularTop, DMColor.specularBottom],
                                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help(e.isFavorite ? "Remove from Favorites" : "Add to Favorites")

            overflowMenu(e)
        }
    }

    private func overflowMenu(_ e: GameLibraryEntry) -> some View {
        Menu {
            Button {
                renameDraft = e.title
                showRename = true
            } label: { Label("Rename…", systemImage: "pencil") }
            Button {
                vm.selectedID = e.id
                vm.openSaveBackups()
            } label: { Label("Back Up Saves…", systemImage: "externaldrive.badge.checkmark") }
            Button { vm.createGameShortcut(e) } label: { Label("Create Dock Shortcut", systemImage: "arrow.up.forward.app") }
            Menu("Add to Collection") {
                if vm.collections.isEmpty {
                    Text("No collections yet")
                } else {
                    ForEach(vm.collections) { col in
                        let isMember = col.gameIDs.contains(e.id)
                        Button { vm.toggleGame(e, inCollection: col.id) } label: {
                            Label(col.name, systemImage: isMember ? "checkmark.circle.fill" : col.symbolName)
                        }
                    }
                }
                Divider()
                Button("Manage Collections…") { vm.openCollectionsManager() }
            }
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
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(DMColor.ink)
                .frame(width: 38, height: 38)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(LinearGradient(colors: [DMColor.specularTop, DMColor.specularBottom],
                                                              startPoint: .top, endPoint: .bottom), lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More actions")
    }

    private func commitRename() {
        let name = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != entry.title else { return }
        let old = entry.title
        vm.update(entry.id) { $0.title = name }
        vm.showToast("Renamed \(old) to \(name)", systemImage: "pencil", tone: .neutral)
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

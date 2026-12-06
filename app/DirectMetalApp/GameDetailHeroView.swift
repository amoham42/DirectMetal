import AppKit
import SwiftUI

// Minimal Game Detail Hero: real squircle game icon, title, playtime (only if played), Play CTA,
// favorite star and overflow menu. Zero redundant eyebrows or status pills.

struct GameDetailHero: View {
    @ObservedObject var vm: DirectMetalViewModel
    let entry: GameLibraryEntry

    @State private var showRename = false
    @State private var renameDraft = ""

    private var isRunningThis: Bool { vm.runningGameID == entry.id }

    private var realMetadata: String? {
        var parts: [String] = []
        if let store = StorefrontKind(storeSource: entry.storeSource)?.cardLabel { parts.append(store) }
        if let pt = LauncherStyle.playtimeText(entry.totalPlaySeconds) { parts.append(pt) }
        if entry.lastPlayedUtc != nil { parts.append(LauncherStyle.lastPlayedText(entry.lastPlayedUtc)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        let e = entry
        ZStack(alignment: .bottomLeading) {
            CinematicGameBackdrop(entry: e, isHero: true)

            HStack(alignment: .bottom, spacing: 20) {
                GameArtworkView(entry: e, style: .icon, size: 80)
                    .shadow(color: .black.opacity(0.22), radius: 12, y: 5)

                VStack(alignment: .leading, spacing: 6) {
                    Text(e.title)
                        .font(DMFont.heroTitle)
                        .foregroundStyle(DMColor.ink)
                        .lineLimit(2)
                        .textSelection(.enabled)
                    if let meta = realMetadata {
                        Text(meta)
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(DMColor.inkMuted)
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
        .frame(height: 276)
        .frame(maxWidth: .infinity)
        .alert("Rename Game", isPresented: $showRename) {
            TextField("Title", text: $renameDraft)
            Button("Rename") { commitRename() }
            Button("Cancel", role: .cancel) {}
        }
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
                .frame(minWidth: 92)
            }
            .buttonStyle(DMPrimaryButtonStyle(large: true))
            .disabled(vm.isRunning || vm.runtimePaths == nil)
            .help("Play \(e.title) (⌘↩)")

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
            Button { vm.revealInFinder(e) } label: { Label("Reveal in Finder", systemImage: "folder") }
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

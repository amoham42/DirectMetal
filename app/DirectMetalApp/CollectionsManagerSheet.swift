import AppKit
import Foundation
import SwiftUI

// Native macOS 15 SwiftUI Game Collections Manager Sheet.
// Manages user-defined collections via GameCollectionsManager (`collections.json`).

private struct CollectionsStatus: Equatable {
    let message: String
    let isError: Bool
}

private let accentColors: [CollectionAccentColor: Color] = [
    .blue: .blue, .purple: .purple, .pink: .pink, .red: .red, .orange: .orange,
    .yellow: .yellow, .green: .green, .teal: .teal, .indigo: .indigo, .gray: .gray,
]

private extension CollectionAccentColor {
    var swiftUIColor: Color { accentColors[self] ?? .blue }
}

private let curatedCollectionSymbols: [String] = [
    "folder.fill", "gamecontroller.fill", "star.fill", "flame.fill", "sparkles",
    "trophy.fill", "bolt.fill", "heart.fill", "bookmark.fill", "flag.fill",
]

struct CollectionsManagerSheet: View {
    @ObservedObject var vm: DirectMetalViewModel
    private let onChanged: (() -> Void)?
    private let manager = GameCollectionsManager()
    @Environment(\.dismiss) private var dismiss

    @State private var document = GameCollectionsDocument()
    @State private var selectedCollectionID: String?
    @State private var gameSearchText = ""
    @State private var status: CollectionsStatus?
    @State private var showNewPopover = false
    @State private var newName = ""
    @State private var newSymbol = GameCollection.defaultSymbolName
    @State private var newAccent: CollectionAccentColor = .blue
    @State private var newFormError: String?
    @State private var renamingCollection: GameCollection?
    @State private var renameDraft = ""
    @State private var deletingCollection: GameCollection?

    init(vm: DirectMetalViewModel, onChanged: (() -> Void)? = nil) {
        self.vm = vm
        self.onChanged = onChanged
    }

    // MARK: Derived state

    private var validGameIDs: Set<String> { Set(vm.library.map(\.id)) }

    private var staleMembershipCount: Int {
        let valid = validGameIDs
        return document.collections.reduce(0) { $0 + $1.gameIDs.filter { !valid.contains($0) }.count }
    }

    private var selectedCollection: GameCollection? {
        selectedCollectionID.flatMap { id in document.collections.first(where: { $0.id == id }) }
    }

    private var filteredLibrary: [GameLibraryEntry] {
        let sorted = vm.library.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
        let q = gameSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return sorted }
        return sorted.filter { e in
            e.title.localizedCaseInsensitiveContains(q)
                || e.exePath.localizedCaseInsensitiveContains(q)
                || (e.storeSource?.localizedCaseInsensitiveContains(q) ?? false)
                || e.detectedAPIs.contains(where: { $0.localizedCaseInsensitiveContains(q) })
                || LauncherStyle.apiBadges(for: e).contains(where: { $0.text.localizedCaseInsensitiveContains(q) })
        }
    }

    // MARK: Body

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            if document.collections.isEmpty {
                ContentUnavailableView {
                    Label("No Game Collections Yet", systemImage: "rectangle.stack.badge.plus")
                } description: {
                    Text("Group your Windows games into custom collections like RPGs, Co-op, or Favorites.")
                } actions: {
                    Button { openNewCollectionForm() } label: { Label("Create Your First Collection", systemImage: "plus.circle.fill") }
                        .buttonStyle(DMPrimaryButtonStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    collectionsListColumn.frame(width: 240)
                    Rectangle().fill(DMColor.hairline).frame(width: 1)
                    membershipEditorColumn.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let status {
                DMHairline()
                statusBanner(status)
            }
            footerBar
        }
        .frame(minWidth: 720, idealWidth: 800, minHeight: 500, idealHeight: 580)
        .onAppear { reloadCollections() }
        .alert("Rename Collection",
               isPresented: Binding(get: { renamingCollection != nil }, set: { if !$0 { renamingCollection = nil } }),
               presenting: renamingCollection) { target in
            TextField("Collection name", text: $renameDraft)
            Button("Rename") { commitRename(target) }
                .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) { renamingCollection = nil }
        } message: { target in
            Text("Enter a new display name for “\(target.name)”.")
        }
        .alert("Delete Collection “\(deletingCollection?.name ?? "")”?",
               isPresented: Binding(get: { deletingCollection != nil }, set: { if !$0 { deletingCollection = nil } }),
               presenting: deletingCollection) { target in
            Button("Delete", role: .destructive) { commitDelete(target) }
            Button("Cancel", role: .cancel) { deletingCollection = nil }
        } message: { target in
            let n = target.gameIDs.count
            Text("Removes the collection and its \(n) game tag\(n == 1 ? "" : "s"). Games and prefixes stay untouched.")
        }
    }

    // MARK: Header & New Collection popover

    private var headerBar: some View {
        DMSheetHeader(
            title: "Game Collections",
            subtitle: "\(document.collections.count) collection\(document.collections.count == 1 ? "" : "s") · group your library into custom shelves",
            systemImage: "rectangle.stack.fill"
        ) {
            HStack(spacing: DMSpacing.sm) {
                if staleMembershipCount > 0 {
                    Button { pruneStaleMemberships() } label: {
                        Label("Prune Stale (\(staleMembershipCount))", systemImage: "sparkles.rectangle.stack")
                            .monospacedDigit()
                    }
                    .controlSize(.small).tint(DMColor.warning)
                    .help("Remove \(staleMembershipCount) stale game ID\(staleMembershipCount == 1 ? "" : "s") not in your library")
                }

                Button { openNewCollectionForm() } label: {
                    Label("New Collection", systemImage: "plus")
                }
                .controlSize(.small).buttonStyle(.borderedProminent).tint(DMColor.accent)
                .popover(isPresented: $showNewPopover, arrowEdge: .bottom) { newCollectionPopover }
            }
        }
    }

    private var newCollectionPopover: some View {
        let iconCols = Array(repeating: GridItem(.fixed(32), spacing: 6), count: 5)
        let colorCols = Array(repeating: GridItem(.fixed(24), spacing: 8), count: 5)
        let tint = newAccent.swiftUIColor

        return VStack(alignment: .leading, spacing: DMSpacing.md - 2) {
            HStack(spacing: DMSpacing.sm) {
                Image(systemName: newSymbol)
                    .font(.headline).foregroundStyle(tint).frame(width: 24, height: 24)
                    .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text("New Collection").font(.headline).foregroundStyle(DMColor.ink)
            }
            TextField("Collection name (e.g. RPGs, Co-op…)", text: $newName)
                .textFieldStyle(.roundedBorder)
                .onSubmit { createNewCollection() }

            DMSectionHeader("Icon")
            LazyVGrid(columns: iconCols, spacing: 6) {
                ForEach(curatedCollectionSymbols, id: \.self) { symbol in
                    let active = newSymbol == symbol
                    Button { newSymbol = symbol } label: {
                        Image(systemName: symbol)
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(active ? tint : DMColor.inkMuted)
                            .frame(width: 30, height: 28)
                            .background(active ? tint.opacity(0.18) : DMColor.surfaceRaised,
                                        in: RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous)
                                .strokeBorder(active ? tint.opacity(0.65) : DMColor.hairline, lineWidth: active ? 1.2 : 1))
                    }
                    .buttonStyle(.plain).help(symbol)
                }
            }

            DMSectionHeader("Accent Color")
            LazyVGrid(columns: colorCols, spacing: 8) {
                ForEach(CollectionAccentColor.allCases, id: \.self) { accent in
                    let active = newAccent == accent
                    Button { newAccent = accent } label: {
                        Circle().fill(accent.swiftUIColor).frame(width: 20, height: 20)
                            .overlay(Circle().strokeBorder(DMColor.ink.opacity(active ? 0.85 : 0), lineWidth: 2).padding(-2))
                            .overlay { if active { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) } }
                    }
                    .buttonStyle(.plain).help(accent.displayName)
                }
            }

            if let newFormError {
                Label(newFormError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(DMColor.danger).fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("Cancel") { showNewPopover = false }.buttonStyle(DMSecondaryButtonStyle())
                Spacer()
                Button("Create") { createNewCollection() }
                    .buttonStyle(DMPrimaryButtonStyle())
                    .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.top, DMSpacing.xs)
        }
        .padding(DMSpacing.lg).frame(width: 248)
    }

    // MARK: Left column — Collections list

    private var collectionsListColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            DMSectionHeader(title: "Collections") {
                Text("\(document.collections.count)").monospacedDigit().foregroundStyle(DMColor.inkFaint)
            }
            .padding(.horizontal, DMSpacing.md).padding(.vertical, DMSpacing.md - 2)
            DMHairline()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DMSpacing.xs) {
                    ForEach(document.collections) { col in
                        CollectionRowView(
                            collection: col,
                            isSelected: col.id == selectedCollectionID,
                            staleCount: staleCount(for: col),
                            onSelect: { selectedCollectionID = col.id },
                            onRename: { renameDraft = col.name; renamingCollection = col },
                            onDelete: { deletingCollection = col }
                        )
                    }
                }
                .padding(DMSpacing.md - 2)
            }
        }
        .background(DMColor.surface)
    }

    // MARK: Right column — Membership editor

    @ViewBuilder
    private var membershipEditorColumn: some View {
        if let col = selectedCollection {
            let memberIDs = Set(col.gameIDs)
            let matching = filteredLibrary
            let addableCount = matching.filter { !memberIDs.contains($0.id) }.count
            let staleInCol = staleCount(for: col)
            let tint = col.accentColor.swiftUIColor

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: DMSpacing.md - 2) {
                    Image(systemName: col.symbolName)
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(tint).frame(width: 28, height: 28)
                        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(col.name).font(.headline).foregroundStyle(DMColor.ink).lineLimit(1)
                        HStack(spacing: DMSpacing.sm - 2) {
                            Text("\(col.gameIDs.count) of \(vm.library.count) game\(vm.library.count == 1 ? "" : "s")")
                                .font(.caption.monospacedDigit()).foregroundStyle(DMColor.inkMuted)
                            if staleInCol > 0 {
                                Text("· \(staleInCol) stale").font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(DMColor.warning)
                            }
                        }
                    }
                    Spacer(minLength: DMSpacing.sm)
                    if !vm.library.isEmpty {
                        if addableCount > 0 {
                            Button("Select All Matching") { selectAllMatching(matching, in: col) }.controlSize(.small)
                        }
                        if !col.gameIDs.isEmpty {
                            Button("Clear Collection") { clearCollection(col) }.controlSize(.small)
                        }
                    }
                }
                .padding(.horizontal, DMSpacing.xl - 4).padding(.vertical, DMSpacing.md)
                DMHairline()

                if vm.library.isEmpty {
                    ContentUnavailableView("Your Library Is Empty", systemImage: "gamecontroller",
                                           description: Text("Scan your library or drop a Windows .exe into DirectMetal first, then assign games here."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    gameSearchBar(matchCount: matching.count)
                    if matching.isEmpty {
                        ContentUnavailableView { Label("No Matching Games", systemImage: "magnifyingglass") }
                            description: { Text("No library games match “\(gameSearchText)”.") }
                            actions: { Button("Clear Search") { gameSearchText = "" }.buttonStyle(.link) }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: DMSpacing.sm - 2) {
                                ForEach(matching) { entry in
                                    MembershipGameRow(entry: entry, isMember: memberIDs.contains(entry.id),
                                                      accent: DMColor.accent, onToggle: { toggleMembership(entry, in: col) })
                                }
                            }
                            .padding(.horizontal, DMSpacing.xl - 4).padding(.bottom, DMSpacing.lg)
                        }
                    }
                }
            }
        } else {
            ContentUnavailableView("Select a Collection", systemImage: "sidebar.left",
                                   description: Text("Choose a collection on the left to manage its games."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func gameSearchBar(matchCount: Int) -> some View {
        HStack(spacing: DMSpacing.sm) {
            Image(systemName: "magnifyingglass").foregroundStyle(DMColor.inkMuted).font(.callout)
            TextField("Search library games by title, API, or store…", text: $gameSearchText)
                .textFieldStyle(.plain).font(.callout)
            if !gameSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("\(matchCount) of \(vm.library.count)").font(.caption.monospacedDigit()).foregroundStyle(DMColor.inkMuted)
                Button { gameSearchText = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(DMColor.inkFaint) }
                    .buttonStyle(.plain).help("Clear search")
            }
        }
        .padding(.horizontal, DMSpacing.md - 2).padding(.vertical, DMSpacing.sm - 2)
        .background(DMColor.surface, in: RoundedRectangle(cornerRadius: DMRadius.sm + 2, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DMRadius.sm + 2, style: .continuous).strokeBorder(DMColor.hairline, lineWidth: 1))
        .padding(.horizontal, DMSpacing.xl - 4).padding(.vertical, DMSpacing.md - 2)
    }

    // MARK: Status banner & footer

    private func statusBanner(_ banner: CollectionsStatus) -> some View {
        let tone: DMTone = banner.isError ? .danger : .success
        return HStack(spacing: DMSpacing.sm) {
            Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(tone.foreground)
            Text(banner.message).font(.callout).foregroundStyle(DMColor.ink).lineLimit(2)
            Spacer(minLength: DMSpacing.sm)
            Button { status = nil } label: { Image(systemName: "xmark").font(.caption.weight(.semibold)) }
                .buttonStyle(.plain).foregroundStyle(DMColor.inkMuted).help("Dismiss status message")
        }
        .padding(.horizontal, DMSpacing.xl - 4).padding(.vertical, DMSpacing.sm).background(tone.fill)
    }

    private var footerBar: some View {
        DMSheetFooter {
            HStack(spacing: DMSpacing.sm - 2) {
                Image(systemName: "doc.text").font(.caption).foregroundStyle(DMColor.inkFaint)
                Text(LaunchDiagnostics.redactHome(manager.collectionsURL.path))
                    .font(.caption.monospaced()).foregroundStyle(DMColor.inkFaint)
                    .truncationMode(.middle).textSelection(.enabled)
            }
        } trailing: {
            Button("Done") { dismiss() }
                .buttonStyle(DMPrimaryButtonStyle())
                .keyboardShortcut(.cancelAction)
        }
    }

    // MARK: Actions

    private func staleCount(for col: GameCollection) -> Int {
        let valid = validGameIDs
        return col.gameIDs.filter { !valid.contains($0) }.count
    }

    private func reloadCollections(select preferredID: String? = nil) {
        let loaded = manager.load()
        document = loaded
        if let preferredID, loaded.collections.contains(where: { $0.id == preferredID }) {
            selectedCollectionID = preferredID
        } else if let current = selectedCollectionID, loaded.collections.contains(where: { $0.id == current }) {
            selectedCollectionID = current
        } else {
            selectedCollectionID = loaded.collections.first?.id
        }
    }

    private func runMutation(select preferredID: String? = nil, _ work: () throws -> String?) {
        do {
            guard let msg = try work() else { return }
            reloadCollections(select: preferredID)
            status = CollectionsStatus(message: msg, isError: false)
            onChanged?()
        } catch {
            status = CollectionsStatus(message: error.localizedDescription, isError: true)
        }
    }

    private func mutateStoredCollection(id: String, _ edit: (inout GameCollection) -> String?) {
        runMutation(select: id) {
            var doc = manager.load()
            guard let idx = doc.collections.firstIndex(where: { $0.id == id }),
                  let msg = edit(&doc.collections[idx]) else { return nil }
            doc.collections[idx].updatedAtUtc = GameCollectionsManager.utcTimestamp()
            try manager.save(doc)
            return msg
        }
    }

    private func openNewCollectionForm() {
        newName = ""; newSymbol = GameCollection.defaultSymbolName; newAccent = .blue; newFormError = nil
        showNewPopover = true
    }

    private func createNewCollection() {
        do {
            let created = try manager.createCollection(name: newName, symbolName: newSymbol, accentColor: newAccent)
            newFormError = nil; showNewPopover = false
            reloadCollections(select: created.id)
            status = CollectionsStatus(message: "Created collection “\(created.name)”.", isError: false)
            onChanged?()
        } catch {
            newFormError = error.localizedDescription
        }
    }

    private func commitRename(_ target: GameCollection) {
        renamingCollection = nil
        runMutation(select: target.id) {
            let updated = try manager.renameCollection(id: target.id, to: renameDraft)
            return "Renamed “\(target.name)” to “\(updated.name)”."
        }
    }

    private func commitDelete(_ target: GameCollection) {
        deletingCollection = nil
        let nextID: String? = {
            guard let i = document.collections.firstIndex(where: { $0.id == target.id }) else { return nil }
            return i + 1 < document.collections.count ? document.collections[i + 1].id : (i > 0 ? document.collections[i - 1].id : nil)
        }()
        runMutation(select: nextID) {
            try manager.deleteCollection(id: target.id)
            return "Deleted collection “\(target.name)”."
        }
    }

    private func toggleMembership(_ entry: GameLibraryEntry, in col: GameCollection) {
        runMutation(select: col.id) {
            let res = try manager.toggleGame(entry.id, in: col.id)
            return res.isMember ? "Added “\(entry.title)” to “\(res.collection.name)”."
                                : "Removed “\(entry.title)” from “\(res.collection.name)”."
        }
    }

    private func selectAllMatching(_ entries: [GameLibraryEntry], in col: GameCollection) {
        mutateStoredCollection(id: col.id) { stored in
            let existing = Set(stored.gameIDs)
            let additions = entries.map(\.id).filter { !existing.contains($0) }
            guard !additions.isEmpty else { return nil }
            stored.gameIDs.append(contentsOf: additions)
            return "Added \(additions.count) game\(additions.count == 1 ? "" : "s") to “\(stored.name)”."
        }
    }

    private func clearCollection(_ col: GameCollection) {
        mutateStoredCollection(id: col.id) { stored in
            let removed = stored.gameIDs.count
            guard removed > 0 else { return nil }
            stored.gameIDs.removeAll()
            return "Cleared \(removed) game\(removed == 1 ? "" : "s") from “\(stored.name)”."
        }
    }

    private func pruneStaleMemberships() {
        runMutation {
            let pruned = try manager.pruneMissingGames(validGameIDs: validGameIDs)
            return "Pruned \(pruned) stale game reference\(pruned == 1 ? "" : "s") across collections."
        }
    }
}

// MARK: - Row subviews

private struct CollectionRowView: View {
    let collection: GameCollection
    let isSelected: Bool
    let staleCount: Int
    let onSelect: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void
    @State private var isHovering = false

    var body: some View {
        let tint = collection.accentColor.swiftUIColor
        let badgeTone: DMTone = staleCount > 0 ? .warning : (isSelected ? .accent : .neutral)
        let shape = RoundedRectangle(cornerRadius: DMRadius.sm + 2, style: .continuous)

        HStack(spacing: DMSpacing.sm) {
            Image(systemName: collection.symbolName)
                .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(tint).frame(width: 22, height: 22)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: DMRadius.xs + 1, style: .continuous))
            Text(collection.name)
                .font(.callout.weight(isSelected ? .semibold : .regular)).foregroundStyle(DMColor.ink)
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: DMSpacing.xs)
            if isHovering || isSelected {
                HStack(spacing: DMSpacing.xs) {
                    Button(action: onRename) { Image(systemName: "pencil").font(.system(size: 10.5, weight: .medium)) }
                        .buttonStyle(.plain).foregroundStyle(DMColor.inkMuted).help("Rename \(collection.name)")
                    Button(action: onDelete) { Image(systemName: "trash").font(.system(size: 10.5, weight: .medium)) }
                        .buttonStyle(.plain).foregroundStyle(DMColor.inkMuted).help("Delete \(collection.name)")
                }
            }
            DMPill(text: "\(collection.gameIDs.count)", tone: badgeTone, monospaced: true)
        }
        .padding(.horizontal, DMSpacing.sm + 1).padding(.vertical, DMSpacing.sm - 1).frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? DMColor.surfaceRaised : (isHovering ? DMColor.surface : .clear), in: shape)
        .overlay(shape.strokeBorder(isSelected ? DMColor.hairlineStrong : .clear, lineWidth: 1))
        .contentShape(shape)
        .onTapGesture(perform: onSelect)
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Rename…", action: onRename)
            Divider()
            Button("Delete…", role: .destructive, action: onDelete)
        }
    }
}

private struct MembershipGameRow: View {
    let entry: GameLibraryEntry
    let isMember: Bool
    let accent: Color
    let onToggle: () -> Void

    var body: some View {
        let badges = LauncherStyle.apiBadges(for: entry)
        let shape = RoundedRectangle(cornerRadius: DMRadius.sm + 2, style: .continuous)
        Button(action: onToggle) {
            HStack(spacing: DMSpacing.md - 2) {
                Image(systemName: isMember ? "checkmark.square.fill" : "square")
                    .font(.system(size: 15, weight: .medium)).foregroundStyle(isMember ? accent : DMColor.inkFaint)
                GameArtworkView(entry: entry, style: .icon, size: 28)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: DMSpacing.sm - 2) {
                        Text(entry.title).font(.callout.weight(.medium)).foregroundStyle(DMColor.ink).lineLimit(1).truncationMode(.tail)
                        if entry.isFavorite {
                            Image(systemName: "star.fill").font(.caption2).foregroundStyle(DMColor.warning).help("Favorite")
                        }
                    }
                    if !badges.isEmpty || entry.storeSource != nil {
                        HStack(spacing: 4) {
                            StorePill(source: entry.storeSource, gameID: entry.storeGameID ?? entry.steamAppID)
                            ForEach(badges) { BadgeView(badge: $0) }
                        }
                    }
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, DMSpacing.md - 2).padding(.vertical, DMSpacing.sm - 1).frame(maxWidth: .infinity, alignment: .leading)
            .background(isMember ? accent.opacity(0.10) : DMColor.surface, in: shape)
            .overlay(shape.strokeBorder(isMember ? accent.opacity(0.32) : DMColor.hairline, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isMember ? .isSelected : [])
    }
}

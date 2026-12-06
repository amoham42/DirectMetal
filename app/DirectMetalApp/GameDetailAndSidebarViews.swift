import AppKit
import SwiftUI

// Apple Games pushed Game Detail Page: full-bleed cinematic hero bleeding under the top floating
// Liquid Glass Back button & tab bar, horizontal Metadata Ribbon with Trazo accents, Crash Recovery
// card when needed, consumer Quick Settings card, and collapsed Advanced & Troubleshooting drawer.

enum GameDetailTab: String, CaseIterable, Identifiable {
    case play = "Play & Graphics"
    case environment = "Environment & Mods"
    case diagnostics = "Diagnostics & Storage"

    static let defaultsKey = "DirectMetal.detailTab"
    var id: String { rawValue }
}

struct GameDetailView: View {
    @ObservedObject var vm: DirectMetalViewModel
    @ObservedObject var peripherals: PeripheralMonitor
    let entry: GameLibraryEntry
    var onBack: (() -> Void)? = nil

    @AppStorage(GameDetailTab.defaultsKey) private var tabRaw = GameDetailTab.play.rawValue
    @State private var driftItem: ExecutableDriftItem?
    @State private var verifying = false
    @State private var showAdvanced = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var live: GameLibraryEntry { vm.library.first(where: { $0.id == entry.id }) ?? entry }

    private var tab: Binding<GameDetailTab> {
        Binding(get: { GameDetailTab(rawValue: tabRaw) ?? .play }, set: { tabRaw = $0.rawValue })
    }

    var body: some View {
        let e = live
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                GameDetailHero(vm: vm, entry: e)

                VStack(alignment: .leading, spacing: 24) {
                    if vm.runtimePaths == nil {
                        RuntimeSetupCard(vm: vm)
                    }

                    metadataRibbon(e)

                    if let failed = vm.failedLaunch(for: e.id) {
                        LaunchRecoveryCard(vm: vm, entry: e, diagnostics: failed)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                    }

                    GameQuickControlsCard(vm: vm, peripherals: peripherals, entry: e)

                    advancedDisclosure(e)
                }
                .padding(.horizontal, DMSpacing.gutter)
                .padding(.top, 8)
                .padding(.bottom, 76)
                .frame(maxWidth: DMLayout.contentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .onExitCommand {
            if let onBack {
                onBack()
            } else {
                vm.showStorefrontsView = false
                vm.showGalleryView = true
            }
        }
        .animation(reduceMotion ? nil : DMMotion.smooth, value: vm.failedLaunch(for: e.id) != nil)
    }

    // MARK: Apple Games Metadata Ribbon

    private func metadataRibbon(_ e: GameLibraryEntry) -> some View {
        let storeKind = StorefrontKind(storeSource: e.storeSource)
        let storeText = storeKind?.cardLabel ?? "Local"
        let storeSticker = storeKind?.trazoSticker ?? .gameCoin
        let playtime = LauncherStyle.playtimeText(e.totalPlaySeconds) ?? "Unplayed"
        let controllerLabel = peripherals.controllers.first?.summary ?? "Supported"
        let statusText = e.profileID != nil ? "Optimized" : "Ready"

        return DMCard(padding: 0, radius: DMRadius.container) {
            HStack(spacing: 0) {
                ribbonCell(eyebrow: "STORE", value: storeText, sticker: storeSticker)
                ribbonDivider
                ribbonCell(eyebrow: "STATUS", value: statusText, sticker: .gameXpBadge)
                ribbonDivider
                ribbonCell(eyebrow: "PLAYTIME", value: playtime, sticker: .trophy)
                ribbonDivider
                ribbonCell(eyebrow: "CONTROLLER", value: controllerLabel, sticker: .mechanicalKeyboard)
                ribbonDivider
                ribbonCell(eyebrow: "HARDWARE", value: vm.gpuInfo.gpuName, sticker: .crtMonitor)
            }
            .padding(.vertical, 14)
        }
    }

    private func ribbonCell(eyebrow: String, value: String, sticker: TrazoSticker) -> some View {
        VStack(spacing: 5) {
            Text(eyebrow)
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(DMColor.inkFaint)
            TrazoStickerView(sticker: sticker, size: 22)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundStyle(DMColor.ink)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
    }

    private var ribbonDivider: some View {
        Rectangle()
            .fill(DMColor.hairline)
            .frame(width: 1, height: 38)
    }

    // MARK: Advanced & Troubleshooting

    private func advancedDisclosure(_ e: GameLibraryEntry) -> some View {
        VStack(alignment: .leading, spacing: DMSpacing.lg) {
            Button {
                if reduceMotion {
                    showAdvanced.toggle()
                } else {
                    withAnimation(DMMotion.smooth) { showAdvanced.toggle() }
                }
            } label: {
                DMCard(padding: 16, radius: DMRadius.container) {
                    HStack(spacing: DMSpacing.md) {
                        TrazoStickerBadge(sticker: .headphones, pastel: .lavender, size: 38)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Advanced & Troubleshooting")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundStyle(DMColor.ink)
                            Text("Engine, graphics backend, Wine prefix, mods, launch plan & shader cache")
                                .font(DMFont.rowCaption)
                                .foregroundStyle(DMColor.inkMuted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: DMSpacing.sm)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(DMColor.inkFaint)
                            .rotationEffect(.degrees(showAdvanced ? 90 : 0))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .dmHoverLift(cornerRadius: DMRadius.container)

            if showAdvanced {
                advancedContent(e)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func advancedContent(_ e: GameLibraryEntry) -> some View {
        VStack(alignment: .leading, spacing: DMSpacing.lg) {
            HStack(spacing: DMSpacing.md) {
                Picker("Inspector", selection: tab) {
                    ForEach(GameDetailTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer(minLength: DMSpacing.sm)
                Button("Inspect Launch Plan…") {
                    vm.selectedID = e.id
                    vm.openLaunchPlan()
                }
                .buttonStyle(DMSecondaryButtonStyle())
            }
            switch tab.wrappedValue {
            case .play:
                GamePlaySettingsTab(vm: vm, peripherals: peripherals, entry: e)
            case .environment:
                GameEnvironmentTab(vm: vm, entry: e, driftItem: driftItem, isVerifying: verifying) {
                    verifyExecutable(e)
                }
            case .diagnostics:
                VStack(alignment: .leading, spacing: DMSpacing.xl) {
                    PeripheralStrip(monitor: peripherals, onControllers: { vm.openControllers() },
                                    gpuSummary: vm.gpuSummary)
                    GameDiagnosticsTab(vm: vm, entry: e)
                }
            }
            Label("Changes save automatically", systemImage: "checkmark.circle")
                .labelStyle(DMQuietLabelStyle())
                .font(DMFont.rowCaption)
                .foregroundStyle(DMColor.inkFaint)
        }
    }

    private func verifyExecutable(_ e: GameLibraryEntry) {
        guard !verifying else { return }
        verifying = true
        Task { @MainActor in
            let report = await withCheckedContinuation { (cont: CheckedContinuation<ExecutableDriftReport, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    cont.resume(returning: ExecutableDriftDetector.audit(library: [e]))
                }
            }
            driftItem = report.items.first
            verifying = false
            if let item = report.items.first {
                vm.statusMessage = "Verified \(e.title): \(item.status.rawValue). \(item.recommendation)"
            }
        }
    }
}

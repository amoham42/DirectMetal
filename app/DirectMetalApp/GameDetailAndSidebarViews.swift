import AppKit
import SwiftUI

// Minimal Game Detail Page: Hero, Recovery Card (only on crash), Quick Settings, and collapsed Advanced.
// Zero filler metadata ribbons or unrequested hardware readouts.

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

                VStack(alignment: .leading, spacing: 20) {
                    if vm.runtimePaths == nil {
                        RuntimeSetupCard(vm: vm)
                    }

                    if let failed = vm.failedLaunch(for: e.id) {
                        LaunchRecoveryCard(vm: vm, entry: e, diagnostics: failed)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                    }

                    GameQuickControlsCard(vm: vm, peripherals: peripherals, entry: e)

                    advancedDisclosure(e)
                }
                .padding(.horizontal, DMSpacing.gutter)
                .padding(.top, 10)
                .padding(.bottom, 64)
                .frame(maxWidth: DMLayout.detailContentMaxWidth, alignment: .leading)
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

    private func advancedDisclosure(_ e: GameLibraryEntry) -> some View {
        VStack(alignment: .leading, spacing: DMSpacing.lg) {
            Button {
                if reduceMotion {
                    showAdvanced.toggle()
                } else {
                    withAnimation(DMMotion.smooth) { showAdvanced.toggle() }
                }
            } label: {
                DMCard(padding: 14, radius: DMRadius.container) {
                    HStack(spacing: DMSpacing.md) {
                        TrazoStickerBadge(sticker: .headphones, pastel: .lavender, size: 32)
                        Text("Advanced")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(DMColor.ink)
                        Spacer(minLength: DMSpacing.sm)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11.5, weight: .bold))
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
                Button("Launch Plan…") {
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

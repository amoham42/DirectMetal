import AppKit
import SwiftUI

// MARK: - Controller mapping, dead zones + live tester

struct ControllerMappingSheet: View {
    let entry: GameLibraryEntry?
    @Environment(\.dismiss) private var dismiss
    @StateObject private var tester = ControllerLiveTester()
    @State private var perGame: Bool
    @State private var draft: ControllerMappingProfile
    @State private var source: String
    @State private var saveError: String?
    @State private var showEnv = false

    init(entry: GameLibraryEntry?) {
        self.entry = entry
        let hasGameProfile = entry.map { ControllerMappingManager.storedProfile(for: $0.id) != nil } ?? false
        let resolved = ControllerMappingManager.resolvedProfile(for: hasGameProfile ? entry?.id : nil)
        _perGame = State(initialValue: hasGameProfile)
        _draft = State(initialValue: resolved.profile)
        _source = State(initialValue: resolved.source)
    }

    private var scopeKey: String {
        perGame ? (entry?.id ?? ControllerMappingManager.defaultKey) : ControllerMappingManager.defaultKey
    }

    private func reload() {
        let r = ControllerMappingManager.resolvedProfile(for: perGame ? entry?.id : nil)
        draft = r.profile
        source = r.source
    }

    private func persist() {
        do {
            try ControllerMappingManager.setProfile(draft, for: scopeKey)
            saveError = nil
        } catch {
            saveError = "Could not save controller profile: \(error.localizedDescription)"
        }
        source = ControllerMappingManager.resolvedProfile(for: perGame ? entry?.id : nil).source
    }

    /// Edits that save immediately.
    private func binding<T>(_ kp: WritableKeyPath<ControllerMappingProfile, T>) -> Binding<T> {
        Binding(get: { draft[keyPath: kp] }, set: { draft[keyPath: kp] = $0; persist() })
    }

    private var sourceText: String {
        switch source {
        case "game": return "Custom profile for this game"
        case "global": return perGame ? "Inherits the global profile until you change something" : "Global profile (all games without their own)"
        default: return "Stock behavior — no controller environment is added at launch"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DMSheetHeader(
                title: "Controller Mapping & Dead Zones",
                subtitle: "Remap buttons, tune stick dead zones and verify input live before launching.",
                systemImage: "gamecontroller.fill"
            ) {
                DMPill(
                    text: tester.activeControllerName ?? "No controller",
                    systemImage: tester.activeControllerName == nil ? "gamecontroller" : "dot.radiowaves.left.and.right",
                    tone: tester.activeControllerName == nil ? .neutral : .success
                )
            }

            ScrollView {
                VStack(alignment: .leading, spacing: DMSpacing.xl) {
                    scopeAndPreset
                    HStack(alignment: .top, spacing: DMSpacing.lg) {
                        remapGrid
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                        VStack(alignment: .leading, spacing: DMSpacing.xl) {
                            sticksAndOptions
                            DMSection("Live Input Tester", systemImage: "waveform.path.ecg") {
                                DMCard {
                                    ControllerTesterView(tester: tester, profile: draft)
                                }
                            }
                        }
                        .frame(width: 330)
                    }
                    envPreview
                }
                .padding(.horizontal, DMSpacing.xl - 4)
                .padding(.vertical, DMSpacing.lg + 4)
            }

            DMSheetFooter {
                HStack(spacing: DMSpacing.sm + 2) {
                    Button(role: .destructive) {
                        do {
                            try ControllerMappingManager.resetProfile(for: scopeKey)
                            saveError = nil
                        } catch {
                            saveError = "Could not reset: \(error.localizedDescription)"
                        }
                        reload()
                    } label: {
                        Label(perGame ? "Reset Game Profile" : "Reset Global Profile", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(DMSecondaryButtonStyle())
                    if let saveError {
                        Text(saveError).foregroundStyle(DMColor.danger).lineLimit(2)
                    } else {
                        Text("Changes save automatically to \(ControllerMappingManager.profilesURL.lastPathComponent) and apply on the next launch.")
                            .foregroundStyle(DMColor.inkFaint)
                    }
                }
            } trailing: {
                Button("Done") { dismiss() }
                    .buttonStyle(DMPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 820, height: 680)
        .onAppear { tester.start() }
        .onDisappear { tester.stop() }
    }

    private var scopeAndPreset: some View {
        DMSection("Profile", systemImage: "person.crop.circle") {
            DMFormCard {
                DMSettingRow(title: "Scope", caption: sourceText) {
                    Picker("Scope", selection: Binding(get: { perGame }, set: { perGame = $0; reload() })) {
                        Text("Global (all games)").tag(false)
                        Text(entry.map { "This game: \($0.title)" } ?? "This game").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .disabled(entry == nil)
                }
                DMSettingRow(title: "Preset", caption: draft.preset.summary, showsDivider: false) {
                    Picker("Preset", selection: Binding(get: { draft.preset }, set: { draft.applyPreset($0); persist() })) {
                        ForEach(ControllerPreset.allCases) { p in Text(p.displayName).tag(p) }
                    }
                    .frame(maxWidth: 300)
                }
            }
        }
    }

    private var remapGrid: some View {
        DMSection("Button Remapping", systemImage: "arrow.left.arrow.right") {
            DMCard {
                Grid(alignment: .leading, horizontalSpacing: DMSpacing.md, verticalSpacing: DMSpacing.xs + 1) {
                    GridRow {
                        Text("PRESS").font(DMFont.eyebrow).tracking(0.6).foregroundStyle(DMColor.inkFaint)
                        Text("GAME RECEIVES").font(DMFont.eyebrow).tracking(0.6).foregroundStyle(DMColor.inkFaint)
                    }
                    ForEach(ControllerMappingProfile.canonicalButtons, id: \.self) { b in
                        let pressed = tester.pressedButtons.contains(b)
                        GridRow {
                            Text(ControllerMappingProfile.label(for: b))
                                .font(.system(size: 13, weight: pressed ? .semibold : .regular))
                                .foregroundStyle(pressed ? DMColor.accent : DMColor.ink)
                            Picker(ControllerMappingProfile.label(for: b), selection: Binding(
                                get: { draft.buttonMap[b] ?? b },
                                set: { draft.buttonMap[b] = $0; draft.preset = .custom; persist() }
                            )) {
                                ForEach(ControllerMappingProfile.canonicalButtons, id: \.self) { t in
                                    Text(ControllerMappingProfile.label(for: t)).tag(t)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 170)
                        }
                    }
                }
            }
        }
    }

    private var sticksAndOptions: some View {
        DMSection("Sticks & Feedback", systemImage: "dial.medium") {
            DMCard {
                VStack(alignment: .leading, spacing: DMSpacing.sm) {
                    deadzoneSlider("Left stick", \.leftDeadzone)
                    deadzoneSlider("Right stick", \.rightDeadzone)
                    DMHairline()
                        .padding(.vertical, DMSpacing.xxs)
                    Toggle("Invert right stick Y (look)", isOn: binding(\.invertRightY))
                    Toggle("Haptics / rumble", isOn: binding(\.enableHaptics))
                }
                .font(DMFont.rowLabel)
                .toggleStyle(.checkbox)
            }
        }
    }

    private func deadzoneSlider(_ title: String, _ kp: WritableKeyPath<ControllerMappingProfile, Double>) -> some View {
        HStack(spacing: DMSpacing.sm) {
            Text(title)
                .foregroundStyle(DMColor.ink)
                .frame(width: 78, alignment: .leading)
            Slider(value: Binding(get: { draft[keyPath: kp] }, set: { draft[keyPath: kp] = ControllerMappingProfile.clampDeadzone($0) }),
                   in: ControllerMappingProfile.deadzoneRange, step: 0.01) { editing in
                if !editing { persist() }
            }
            .tint(DMColor.accent)
            Text(String(format: "%2.0f%%", draft[keyPath: kp] * 100))
                .font(DMFont.metric)
                .foregroundStyle(DMColor.inkMuted)
                .frame(width: 38, alignment: .trailing)
        }
    }

    private var envPreview: some View {
        let env = ControllerMappingManager.environmentOverrides(profile: draft, key: scopeKey)
        return DMSection(
            "Launch Environment",
            systemImage: "terminal",
            caption: "\(env.count) variable\(env.count == 1 ? "" : "s")"
        ) {
            DMCard(padding: DMSpacing.md) {
                DisclosureGroup(isExpanded: $showEnv) {
                    ScrollView(.horizontal) {
                        Text(env.isEmpty ? "No variables (stock profile)."
                             : env.keys.sorted().map { "\($0)=\(env[$0]!.split(separator: "\n").first.map(String.init) ?? "")" }.joined(separator: "\n"))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(DMColor.ink)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(DMSpacing.sm)
                    }
                    .background(DMColor.surfaceRaised, in: RoundedRectangle(cornerRadius: DMRadius.sm, style: .continuous))
                    .padding(.top, DMSpacing.sm)
                } label: {
                    Text("Show variables added at launch (SDL_GAMECONTROLLERCONFIG shows its first mapping)")
                        .font(DMFont.rowCaption)
                        .foregroundStyle(DMColor.inkMuted)
                }
            }
        }
    }
}

/// Visualizes live stick, trigger and button state; buttons show their remapped output.
struct ControllerTesterView: View {
    @ObservedObject var tester: ControllerLiveTester
    let profile: ControllerMappingProfile

    var body: some View {
        VStack(alignment: .leading, spacing: DMSpacing.md - 2) {
            if tester.activeControllerName == nil {
                Text("Connect a Bluetooth or USB controller and press any button.")
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkMuted)
            }
            HStack(alignment: .center, spacing: DMSpacing.md + 2) {
                StickIndicator(label: "L", point: tester.leftStick, deadzone: profile.leftDeadzone, invertY: false)
                StickIndicator(label: "R", point: tester.rightStick, deadzone: profile.rightDeadzone, invertY: profile.invertRightY)
                VStack(spacing: DMSpacing.sm) {
                    TriggerIndicator(label: "LT", value: tester.leftTrigger)
                    TriggerIndicator(label: "RT", value: tester.rightTrigger)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: DMSpacing.xs), count: 8), spacing: DMSpacing.xs) {
                ForEach(ControllerMappingProfile.canonicalButtons, id: \.self) { b in
                    let pressed = tester.pressedButtons.contains(b)
                    let out = profile.buttonMap[b] ?? b
                    let shape = RoundedRectangle(cornerRadius: DMRadius.xs + 1, style: .continuous)
                    VStack(spacing: 0) {
                        Text(ControllerMappingProfile.shortLabel(for: b))
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                        if out != b {
                            Text("→\(ControllerMappingProfile.shortLabel(for: out))")
                                .font(.system(size: 8, weight: .semibold, design: .rounded))
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .foregroundStyle(pressed ? DMColor.accent : DMColor.ink)
                    .background(pressed ? DMColor.accentSurface : DMColor.surfaceRaised, in: shape)
                    .overlay(shape.strokeBorder(pressed ? DMColor.accent.opacity(0.6) : Color.clear, lineWidth: 1))
                }
            }
        }
    }
}

struct StickIndicator: View {
    let label: String
    let point: CGPoint
    let deadzone: Double
    let invertY: Bool
    private let size: CGFloat = 78

    var body: some View {
        let magnitude = sqrt(point.x * point.x + point.y * point.y)
        let inDeadzone = magnitude <= CGFloat(deadzone)
        let r = size / 2
        VStack(spacing: 3) {
            ZStack {
                Circle().fill(DMColor.surface)
                Circle().strokeBorder(DMColor.hairlineStrong, lineWidth: 1)
                Circle()
                    .fill(DMColor.accentSurface)
                    .frame(width: size * CGFloat(deadzone), height: size * CGFloat(deadzone))
                Circle()
                    .fill(inDeadzone ? DMColor.inkFaint : DMColor.accent)
                    .frame(width: 10, height: 10)
                    .offset(x: max(-1, min(1, point.x)) * (r - 6), y: -max(-1, min(1, point.y)) * (r - 6))
            }
            .frame(width: size, height: size)
            Text("\(label) · DZ \(Int((deadzone * 100).rounded()))%\(invertY ? " · Y inv" : "")")
                .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                .foregroundStyle(DMColor.inkMuted)
        }
    }
}

struct TriggerIndicator: View {
    let label: String
    let value: Float

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(DMColor.inkMuted)
                .frame(width: 18)
            ZStack(alignment: .leading) {
                Capsule().fill(DMColor.surfaceRaised)
                Capsule().fill(DMColor.accent).frame(width: 90 * CGFloat(max(0, min(1, value))))
            }
            .frame(width: 90, height: 6)
            Text(String(format: "%3.0f%%", value * 100))
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(DMColor.inkMuted)
                .frame(width: 34, alignment: .trailing)
        }
    }
}

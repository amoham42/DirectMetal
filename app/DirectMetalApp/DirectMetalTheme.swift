import AppKit
import SwiftUI

// DirectMetal design system: one palette, one radius scale, one spacing grid and the shared primitives
// (cards, section headers, pills, aligned form rows, hover lift, sheet chrome) every launcher surface uses.
//
// Rules: graphite/monochrome chrome plus ONE interactive accent (slate blue). Emerald, amber and crimson
// are reserved for health, status and destructive states. No violet, lavender or rainbow tints anywhere.

// MARK: - Colour

enum DMColor {
    /// Resolves per appearance at draw time, so every token works in both macOS Light and Dark Mode.
    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }

    // Ink
    static let ink = Color.primary
    static let inkMuted = Color.secondary
    static let inkFaint = dynamic(light: rgb(0, 0, 0, 0.42), dark: rgb(255, 255, 255, 0.38))

    // Surfaces (translucent, so they sit correctly on sidebar, window and text backgrounds alike)
    static let canvas = Color(nsColor: .windowBackgroundColor)
    static let surface = dynamic(light: rgb(0, 0, 0, 0.028), dark: rgb(255, 255, 255, 0.045))
    static let surfaceRaised = dynamic(light: rgb(0, 0, 0, 0.055), dark: rgb(255, 255, 255, 0.085))
    static let surfaceSolid = dynamic(light: rgb(255, 255, 255), dark: rgb(38, 38, 41))

    // Hairlines (1 pt)
    static let hairline = dynamic(light: rgb(0, 0, 0, 0.10), dark: rgb(255, 255, 255, 0.10))
    static let hairlineStrong = dynamic(light: rgb(0, 0, 0, 0.20), dark: rgb(255, 255, 255, 0.22))

    // The one interactive accent: slate / steel blue.
    static let accent = dynamic(light: rgb(52, 101, 158), dark: rgb(132, 170, 214))
    static let accentSurface = dynamic(light: rgb(52, 101, 158, 0.11), dark: rgb(132, 170, 214, 0.16))

    // Primary call to action: inverted ink for maximum contrast in both appearances.
    static let ctaFill = dynamic(light: rgb(28, 28, 30), dark: rgb(244, 244, 246))
    static let ctaInk = dynamic(light: rgb(255, 255, 255), dark: rgb(20, 20, 22))

    // Semantic (status only)
    static let success = dynamic(light: rgb(24, 128, 84), dark: rgb(72, 196, 138))
    static let warning = dynamic(light: rgb(170, 106, 18), dark: rgb(230, 170, 70))
    static let danger = dynamic(light: rgb(190, 50, 44), dark: rgb(240, 100, 92))
}

enum DMTone {
    case neutral, accent, success, warning, danger

    var foreground: Color {
        switch self {
        case .neutral: return DMColor.inkMuted
        case .accent: return DMColor.accent
        case .success: return DMColor.success
        case .warning: return DMColor.warning
        case .danger: return DMColor.danger
        }
    }

    var fill: Color {
        switch self {
        case .neutral: return DMColor.surfaceRaised
        case .accent: return DMColor.accentSurface
        case .success, .warning, .danger: return foreground.opacity(0.12)
        }
    }

    var stroke: Color {
        self == .neutral ? DMColor.hairline : foreground.opacity(0.28)
    }

    /// Status dot colour; neutral dots read as "idle / not connected".
    var dot: Color {
        self == .neutral ? DMColor.inkFaint : foreground
    }
}

// MARK: - Scales

enum DMRadius {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 6
    static let md: CGFloat = 10
    static let lg: CGFloat = 14
    static let xl: CGFloat = 18

    /// Apple's corner-concentricity rule: a shape nested `inset` points inside a container with corner radius
    /// `outer` uses `outer - inset`, so both curves share one centre. Never negative.
    static func concentric(outer: CGFloat, inset: CGFloat) -> CGFloat {
        max(outer - max(inset, 0), 0)
    }
}

// MARK: - Motion

/// Physical spring vocabulary (macOS 15 / 26 craft): every transition in the launcher uses one of these three.
enum DMMotion {
    /// Hover, press, toggles, star bounce.
    static let snappy = Animation.spring(response: 0.25, dampingFraction: 0.86)
    /// Screen transitions, disclosure expansion, toasts.
    static let smooth = Animation.spring(response: 0.36, dampingFraction: 0.86)
    /// Card insertion, skeleton-to-library crossfade.
    static let gentle = Animation.spring(response: 0.48, dampingFraction: 0.88)

    /// System-wide Reduce Motion (for view-model driven state changes outside a SwiftUI environment).
    @MainActor static var systemReduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// `withAnimation` that degrades to an instant change under Reduce Motion.
    @MainActor static func perform(_ animation: Animation, _ body: () -> Void) {
        if systemReduceMotion {
            body()
        } else {
            withAnimation(animation, body)
        }
    }
}

// MARK: - Specular glass rim

enum DMSpecular {
    /// Top -> bottom rim gradient: bright catch-light fading to near-clear (Dark) or a soft shadow edge (Light).
    static func colors(dark: Bool) -> [Color] {
        dark ? [.white.opacity(0.22), .white.opacity(0.04)] : [.white.opacity(0.75), .black.opacity(0.08)]
    }
}

/// Light-catching top-edge hairline: the Sequoia / Tahoe glass depth cue, built from macOS 15 primitives only.
struct DMSpecularBorder<S: InsettableShape>: View {
    let shape: S
    var lineWidth: CGFloat = 1
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        shape
            .strokeBorder(LinearGradient(colors: DMSpecular.colors(dark: colorScheme == .dark),
                                         startPoint: .top, endPoint: .bottom),
                          lineWidth: lineWidth)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Overlays a specular glass rim (fades in and out with `isActive`).
    func dmSpecularRim<S: InsettableShape>(_ shape: S, isActive: Bool = true) -> some View {
        overlay(DMSpecularBorder(shape: shape).opacity(isActive ? 1 : 0))
    }
}

/// Pulsing emerald "live" indicator (running game, open store). Static under Reduce Motion.
struct DMLiveDot: View {
    var size: CGFloat = 7
    var tone: DMTone = .success
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "circle.fill")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(tone.dot)
            .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
            .accessibilityHidden(true)
    }
}

enum DMSpacing {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

enum DMFont {
    static let eyebrow = Font.system(size: 10.5, weight: .semibold)
    static let pill = Font.system(size: 10.5, weight: .medium)
    static let pillMono = Font.system(size: 10, weight: .medium, design: .monospaced)
    static let rowLabel = Font.system(size: 13)
    static let rowCaption = Font.system(size: 11)
    static let metric = Font.system(size: 13, weight: .medium).monospacedDigit()
    static let heroTitle = Font.system(size: 28, weight: .bold)
}

enum DMLayout {
    /// Shared label column for two-column key/value rows so every value starts on the same line.
    static let labelColumn: CGFloat = 148
    static let rowMinHeight: CGFloat = 30
    static let contentMaxWidth: CGFloat = 980
}

// MARK: - Card

/// Elevated surface with a crisp 1 pt hairline. Nest at most one level deep.
struct DMCard<Content: View>: View {
    var padding: CGFloat = DMSpacing.lg
    var radius: CGFloat = DMRadius.md
    /// Frosted `.regularMaterial` ground with a specular top rim (floating strips, banners).
    var glass = false
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background {
                if glass {
                    shape.fill(.regularMaterial)
                } else {
                    shape.fill(DMColor.surface)
                }
            }
            .overlay(shape.strokeBorder(DMColor.hairline, lineWidth: 1))
            .dmSpecularRim(shape, isActive: glass)
    }
}

/// Grouped form container: rows separated by inset hairlines, like macOS 15 System Settings.
struct DMFormCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        DMCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .padding(.horizontal, DMSpacing.md)
            .padding(.vertical, DMSpacing.xs)
        }
    }
}

struct DMHairline: View {
    var body: some View {
        Rectangle().fill(DMColor.hairline).frame(height: 1)
    }
}

// MARK: - Section header

struct DMSectionHeader<Accessory: View>: View {
    let title: String
    var systemImage: String? = nil
    var caption: String? = nil
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DMSpacing.sm) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(DMColor.inkFaint)
            }
            Text(title.uppercased())
                .font(DMFont.eyebrow)
                .tracking(0.8)
                .foregroundStyle(DMColor.inkMuted)
                .lineLimit(1)
            if let caption {
                Text(caption)
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkFaint)
                    .lineLimit(1)
            }
            Spacer(minLength: DMSpacing.sm)
            accessory
                .font(DMFont.rowCaption)
                .controlSize(.small)
        }
        .padding(.horizontal, DMSpacing.xxs)
    }
}

extension DMSectionHeader where Accessory == EmptyView {
    init(_ title: String, systemImage: String? = nil, caption: String? = nil) {
        self.init(title: title, systemImage: systemImage, caption: caption) { EmptyView() }
    }
}

/// Header + card, the standard block of every inspector tab.
struct DMSection<Accessory: View, Content: View>: View {
    let title: String
    var systemImage: String? = nil
    var caption: String? = nil
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DMSpacing.sm) {
            DMSectionHeader(title: title, systemImage: systemImage, caption: caption) { accessory }
            content
        }
    }
}

extension DMSection where Accessory == EmptyView {
    init(_ title: String, systemImage: String? = nil, caption: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, systemImage: systemImage, caption: caption, accessory: { EmptyView() }, content: content)
    }
}

// MARK: - Pill & status dot

/// Restrained metadata pill: neutral by default, semantic tones only for status.
struct DMPill: View {
    let text: String
    var systemImage: String? = nil
    var tone: DMTone = .neutral
    var monospaced = false

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage {
                Image(systemName: systemImage).font(.system(size: 9, weight: .semibold))
            }
            Text(text)
                .font(monospaced ? DMFont.pillMono : DMFont.pill)
                .monospacedDigit()
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .foregroundStyle(tone.foreground)
        .background(tone.fill, in: RoundedRectangle(cornerRadius: DMRadius.xs, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DMRadius.xs, style: .continuous).strokeBorder(tone.stroke, lineWidth: 1))
    }
}

struct DMStatusDot: View {
    var tone: DMTone = .neutral
    var size: CGFloat = 6

    var body: some View {
        Circle().fill(tone.dot).frame(width: size, height: size)
    }
}

// MARK: - Aligned form rows

/// Two-column settings row: label (+ optional caption) on the leading edge, control pinned to the trailing
/// edge. Every row shares the same insets, so pickers and toggles line up down the whole card.
struct DMSettingRow<Control: View>: View {
    let title: String
    var caption: String? = nil
    var showsDivider = true
    @ViewBuilder var control: Control

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: DMSpacing.lg) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(DMFont.rowLabel).foregroundStyle(DMColor.ink)
                    if let caption {
                        Text(caption)
                            .font(DMFont.rowCaption)
                            .foregroundStyle(DMColor.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                control
                    .labelsHidden()
                    .fixedSize()
            }
            .frame(minHeight: DMLayout.rowMinHeight)
            .padding(.vertical, DMSpacing.sm - 1)
            if showsDivider { DMHairline() }
        }
    }
}

/// Stacked variant for wide inputs (arguments, environment): label line, then a full-width field.
struct DMFieldRow<Field: View>: View {
    let title: String
    var caption: String? = nil
    var showsDivider = true
    @ViewBuilder var field: Field

    var body: some View {
        VStack(alignment: .leading, spacing: DMSpacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(DMFont.rowLabel).foregroundStyle(DMColor.ink)
                Spacer(minLength: DMSpacing.sm)
                if let caption {
                    Text(caption).font(DMFont.rowCaption).foregroundStyle(DMColor.inkMuted).lineLimit(1)
                }
            }
            field
        }
        .padding(.vertical, DMSpacing.md - 2)
        .overlay(alignment: .bottom) { if showsDivider { DMHairline() } }
    }
}

/// Read-only two-column row with a fixed label column (values always start on the same vertical line).
struct DMKeyValueRow<Value: View>: View {
    let label: String
    var showsDivider = true
    @ViewBuilder var value: Value

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: DMSpacing.md) {
                Text(label)
                    .font(DMFont.rowLabel)
                    .foregroundStyle(DMColor.inkMuted)
                    .lineLimit(1)
                    .frame(width: DMLayout.labelColumn, alignment: .leading)
                value
                    .font(DMFont.rowLabel)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: DMLayout.rowMinHeight - 4)
            .padding(.vertical, DMSpacing.xs + 1)
            if showsDivider { DMHairline() }
        }
    }
}

extension DMKeyValueRow where Value == DMValueText {
    init(_ label: String, _ text: String, monospaced: Bool = false, showsDivider: Bool = true) {
        self.init(label: label, showsDivider: showsDivider) { DMValueText(text: text, monospaced: monospaced) }
    }
}

struct DMValueText: View {
    let text: String
    var monospaced = false

    var body: some View {
        Text(text)
            .font(monospaced ? .system(size: 12, design: .monospaced) : DMFont.rowLabel)
            .monospacedDigit()
            .foregroundStyle(DMColor.ink)
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
            .help(text)
    }
}

// MARK: - Motion

/// Subtle 2 pt hover lift + border brighten + specular glass rim on a snappy spring.
/// Under Reduce Motion only the border and rim change; never tilts or moves.
struct DMHoverLiftModifier: ViewModifier {
    var cornerRadius: CGFloat = DMRadius.md
    var isActive = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func body(content: Content) -> some View {
        let lifted = hovering && isActive
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .overlay(
                shape
                    .strokeBorder(lifted ? DMColor.hairlineStrong : Color.clear, lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .dmSpecularRim(shape, isActive: lifted)
            .shadow(color: .black.opacity(lifted ? 0.16 : 0), radius: lifted ? 10 : 0, y: lifted ? 4 : 0)
            .offset(y: lifted && !reduceMotion ? -2 : 0)
            .animation(reduceMotion ? nil : DMMotion.snappy, value: lifted)
            .onHover { hovering = $0 }
    }
}

// MARK: - Shimmer

/// Translucent sweep for loading placeholders; a calm static dim under Reduce Motion.
struct DMShimmerModifier: ViewModifier {
    var isActive = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        if !isActive {
            content
        } else if reduceMotion {
            content.opacity(0.72)
        } else {
            content
                .overlay {
                    GeometryReader { geo in
                        let width = geo.size.width
                        LinearGradient(
                            colors: [.clear, .white.opacity(colorScheme == .dark ? 0.10 : 0.55), .clear],
                            startPoint: .leading, endPoint: .trailing
                        )
                        .frame(width: width * 0.6)
                        .offset(x: phase * width * 1.3)
                        .blendMode(colorScheme == .dark ? .plusLighter : .normal)
                    }
                    .allowsHitTesting(false)
                }
                .mask(content)
                .onAppear {
                    withAnimation(.linear(duration: 1.35).repeatForever(autoreverses: false)) { phase = 1.2 }
                }
        }
    }
}

extension View {
    func dmShimmer(isActive: Bool = true) -> some View {
        modifier(DMShimmerModifier(isActive: isActive))
    }
}

extension View {
    func dmHoverLift(cornerRadius: CGFloat = DMRadius.md, isActive: Bool = true) -> some View {
        modifier(DMHoverLiftModifier(cornerRadius: cornerRadius, isActive: isActive))
    }
}

// MARK: - Buttons

/// The one primary call to action (inverted ink capsule). Steps on hover, presses on click.
struct DMPrimaryButtonStyle: ButtonStyle {
    var large = false

    func makeBody(configuration: Configuration) -> some View {
        DMButtonBody(configuration: configuration, primary: true, large: large)
    }
}

/// Quiet secondary pill: raised surface + hairline.
struct DMSecondaryButtonStyle: ButtonStyle {
    var large = false

    func makeBody(configuration: Configuration) -> some View {
        DMButtonBody(configuration: configuration, primary: false, large: large)
    }
}

private struct DMButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let primary: Bool
    let large: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let shape = Capsule(style: .continuous)
        configuration.label
            .font(.system(size: large ? 14 : 12.5, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, large ? 20 : 12)
            .frame(minHeight: large ? 34 : 26)
            .foregroundStyle(primary ? DMColor.ctaInk : (configuration.role == .destructive ? DMColor.danger : DMColor.ink))
            .background(primary ? DMColor.ctaFill : (hovering ? DMColor.surfaceRaised : DMColor.surface), in: shape)
            .overlay(shape.strokeBorder(primary ? Color.clear : (hovering ? DMColor.hairlineStrong : DMColor.hairline), lineWidth: 1))
            .brightness(primary && hovering && isEnabled ? 0.06 : 0)
            .dmSpecularRim(shape, isActive: hovering && isEnabled)
            .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : DMMotion.snappy, value: configuration.isPressed)
            .animation(reduceMotion ? nil : DMMotion.snappy, value: hovering)
            .contentShape(shape)
            .onHover { hovering = $0 }
    }
}

// MARK: - Sheet chrome

/// Shared sheet header: icon tile, title, subtitle and an optional trailing accessory.
struct DMSheetHeader<Accessory: View>: View {
    let title: String
    var subtitle: String? = nil
    var systemImage: String? = nil
    @ViewBuilder var accessory: Accessory

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: DMSpacing.md) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DMColor.ink)
                        .frame(width: 34, height: 34)
                        .background(DMColor.surfaceRaised, in: RoundedRectangle(cornerRadius: DMRadius.sm + 2, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: DMRadius.sm + 2, style: .continuous).strokeBorder(DMColor.hairline))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    if let subtitle {
                        Text(subtitle).font(DMFont.rowCaption).foregroundStyle(DMColor.inkMuted).lineLimit(2)
                    }
                }
                Spacer(minLength: DMSpacing.md)
                accessory.controlSize(.small)
            }
            .padding(.horizontal, DMSpacing.xl - 4)
            .padding(.vertical, DMSpacing.md + 2)
            DMHairline()
        }
    }
}

extension DMSheetHeader where Accessory == EmptyView {
    init(_ title: String, subtitle: String? = nil, systemImage: String? = nil) {
        self.init(title: title, subtitle: subtitle, systemImage: systemImage) { EmptyView() }
    }
}

/// Shared sheet footer: leading status content and trailing actions on one hairline-topped bar.
struct DMSheetFooter<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            DMHairline()
            HStack(spacing: DMSpacing.sm) {
                leading
                    .font(DMFont.rowCaption)
                    .foregroundStyle(DMColor.inkMuted)
                    .lineLimit(1)
                Spacer(minLength: DMSpacing.md)
                trailing
            }
            .padding(.horizontal, DMSpacing.xl - 4)
            .padding(.vertical, DMSpacing.md)
        }
        .background(.bar)
    }
}

extension DMSheetFooter where Leading == EmptyView {
    init(@ViewBuilder trailing: () -> Trailing) {
        self.init(leading: { EmptyView() }, trailing: trailing)
    }
}

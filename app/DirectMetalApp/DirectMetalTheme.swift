import AppKit
import SwiftUI

// DirectMetal Design System — Monotone macOS 27.1 Liquid Glass aesthetic on Meta Astryx tokens:
// Pure neutral monochrome surfaces, native SF Pro typography, concentric radii, translucent glass
// chrome with specular top rims, and quiet spring motion. Zero multi-color noise.

// MARK: - Monotone Accent Tokens (keeps API compatibility while staying strictly monotone)

enum DMPastel: String, CaseIterable, Sendable {
    case periwinkle
    case mint
    case peach
    case butter
    case blush
    case lavender

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }

    var ink: Color {
        switch self {
        case .mint:   return DMColor.dynamic(light: Self.rgb(36, 132, 92), dark: Self.rgb(112, 206, 162))
        case .butter: return DMColor.dynamic(light: Self.rgb(162, 110, 28), dark: Self.rgb(228, 178, 88))
        case .blush:  return DMColor.dynamic(light: Self.rgb(186, 56, 56), dark: Self.rgb(236, 114, 114))
        default:      return DMColor.ink
        }
    }

    var fill: Color {
        switch self {
        case .mint:   return DMColor.dynamic(light: Self.rgb(36, 132, 92, 0.09), dark: Self.rgb(112, 206, 162, 0.13))
        case .butter: return DMColor.dynamic(light: Self.rgb(162, 110, 28, 0.09), dark: Self.rgb(228, 178, 88, 0.13))
        case .blush:  return DMColor.dynamic(light: Self.rgb(186, 56, 56, 0.09), dark: Self.rgb(236, 114, 114, 0.13))
        default:      return DMColor.surfaceRaised
        }
    }

    var border: Color {
        switch self {
        case .mint:   return DMColor.dynamic(light: Self.rgb(36, 132, 92, 0.22), dark: Self.rgb(112, 206, 162, 0.26))
        case .butter: return DMColor.dynamic(light: Self.rgb(162, 110, 28, 0.22), dark: Self.rgb(228, 178, 88, 0.26))
        case .blush:  return DMColor.dynamic(light: Self.rgb(186, 56, 56, 0.22), dark: Self.rgb(236, 114, 114, 0.26))
        default:      return DMColor.hairlineStrong
        }
    }

    static func forTitle(_ title: String) -> DMPastel { .periwinkle }
}

// MARK: - Core Monotone Colour Tokens

enum DMColor {
    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }

    // Pure neutral ink
    static let ink = dynamic(light: rgb(22, 22, 24), dark: rgb(245, 245, 247))
    static let inkMuted = dynamic(light: rgb(104, 104, 110), dark: rgb(156, 156, 164))
    static let inkFaint = dynamic(light: rgb(148, 148, 154), dark: rgb(110, 110, 118))

    // Pure neutral macOS 27.1 Liquid Glass surfaces
    static let canvas = dynamic(light: rgb(246, 246, 247), dark: rgb(20, 20, 22))
    static let surface = dynamic(light: rgb(255, 255, 255, 0.78), dark: rgb(32, 32, 35, 0.76))
    static let surfaceRaised = dynamic(light: rgb(0, 0, 0, 0.048), dark: rgb(255, 255, 255, 0.075))
    static let surfaceSolid = dynamic(light: rgb(255, 255, 255), dark: rgb(34, 34, 37))

    // Crisp neutral hairlines
    static let hairline = dynamic(light: rgb(0, 0, 0, 0.085), dark: rgb(255, 255, 255, 0.095))
    static let hairlineStrong = dynamic(light: rgb(0, 0, 0, 0.18), dark: rgb(255, 255, 255, 0.20))

    // Monotone interactive emphasis (clean neutral graphite / crisp white)
    static let accent = dynamic(light: rgb(28, 28, 30), dark: rgb(244, 244, 246))
    static let accentSurface = dynamic(light: rgb(0, 0, 0, 0.065), dark: rgb(255, 255, 255, 0.11))

    // Primary call to action (inverted neutral ink)
    static let ctaFill = dynamic(light: rgb(24, 24, 26), dark: rgb(245, 245, 247))
    static let ctaInk = dynamic(light: rgb(255, 255, 255), dark: rgb(20, 20, 22))

    // Semantic status only (minimal, reserved strictly for health/error states)
    static let success = dynamic(light: rgb(36, 132, 92), dark: rgb(112, 206, 162))
    static let warning = dynamic(light: rgb(162, 110, 28), dark: rgb(228, 178, 88))
    static let danger = dynamic(light: rgb(186, 56, 56), dark: rgb(236, 114, 114))

    // Liquid Glass specular rim stops
    static let specularTop = dynamic(light: rgb(255, 255, 255, 0.90), dark: rgb(255, 255, 255, 0.22))
    static let specularBottom = dynamic(light: rgb(0, 0, 0, 0.08), dark: rgb(255, 255, 255, 0.04))
    static let specularTopHover = dynamic(light: rgb(255, 255, 255, 0.98), dark: rgb(255, 255, 255, 0.34))
}

enum DMTone {
    case neutral, accent, success, warning, danger

    var foreground: Color {
        switch self {
        case .neutral: return DMColor.inkMuted
        case .accent: return DMColor.ink
        case .success: return DMColor.success
        case .warning: return DMColor.warning
        case .danger: return DMColor.danger
        }
    }

    var fill: Color {
        switch self {
        case .neutral: return DMColor.surfaceRaised
        case .accent: return DMColor.accentSurface
        case .success, .warning, .danger: return foreground.opacity(0.11)
        }
    }

    var stroke: Color {
        self == .neutral || self == .accent ? DMColor.hairline : foreground.opacity(0.26)
    }

    var dot: Color {
        self == .neutral ? DMColor.inkFaint : foreground
    }

    var trazoSticker: TrazoSticker {
        switch self {
        case .neutral: return .sparkleFour
        case .accent: return .gameMintGem
        case .success: return .checkmark
        case .warning, .danger: return .exclamationMark
        }
    }
}

// MARK: - Astryx Shape, Spatial & Native SF Pro Typography Scales

enum DMRadius {
    static let inner: CGFloat = 8
    static let element: CGFloat = 12
    static let container: CGFloat = 16
    static let page: CGFloat = 26

    static let xs: CGFloat = 6
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 22

    static func concentric(outer: CGFloat, inset: CGFloat) -> CGFloat {
        max(0, outer - max(0, inset))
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
    static let gutter: CGFloat = 28
}

enum DMFont {
    static let eyebrow = Font.system(size: 10.5, weight: .semibold)
    static let pill = Font.system(size: 11, weight: .medium)
    static let pillMono = Font.system(size: 10, weight: .medium, design: .monospaced)
    static let rowLabel = Font.system(size: 13, weight: .medium)
    static let rowCaption = Font.system(size: 11.5)
    static let metric = Font.system(size: 13, weight: .medium).monospacedDigit()
    static let sectionTitle = Font.system(size: 19, weight: .semibold)
    static let pageTitle = Font.system(size: 28, weight: .bold)
    static let heroTitle = Font.system(size: 32, weight: .bold)
}

enum DMLayout {
    static let labelColumn: CGFloat = 148
    static let rowMinHeight: CGFloat = 32
    static let contentMaxWidth: CGFloat = 1120
    static let detailContentMaxWidth: CGFloat = 920
    static let topChromeHeight: CGFloat = 56
}

// MARK: - Spring Motion Tokens

enum DMMotion {
    static let snappy = Animation.spring(response: 0.25, dampingFraction: 0.86)
    static let smooth = Animation.spring(response: 0.35, dampingFraction: 0.88)
    static let gentle = Animation.spring(response: 0.45, dampingFraction: 0.90)

    static func screenTransition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.988)), removal: .opacity)
    }

    @MainActor
    static func perform(_ animation: Animation, _ body: () -> Void) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            body()
        } else {
            withAnimation(animation, body)
        }
    }
}

// MARK: - Monotone Canvas & Subtle Game Backdrop

/// Pure calm monotone macOS 27.1 canvas (zero color noise).
struct DMPastelCanvasBackdrop: View {
    var body: some View {
        DMColor.canvas
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Clean monotone glass card backdrop: renders wide Steam/store cover art cleanly when present,
/// or a quiet neutral desaturated backdrop so the game's real icon is the sole focal point.
struct CinematicGameBackdrop: View {
    let entry: GameLibraryEntry
    var isHero = false
    var usesPreloadedBanner = false
    var preloadedBanner: NSImage? = nil
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if usesPreloadedBanner {
            backdropLayer(for: preloadedBanner)
        } else {
            ArtworkImageReader(entry: entry, style: .banner) { image in
                backdropLayer(for: image)
            }
        }
    }

    @ViewBuilder
    private func backdropLayer(for image: NSImage?) -> some View {
        let isDark = colorScheme == .dark
        let wide = image.map(GameArtworkManager.isWideArtwork) ?? false
        DMColor.surface
            .overlay {
                if let image {
                    if wide {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .saturation(0.24)
                            .blur(radius: isHero ? 48 : 30, opaque: true)
                            .scaleEffect(1.32)
                            .opacity(isDark ? 0.42 : 0.24)
                    }
                }
            }
            .overlay {
                if isHero {
                    LinearGradient(
                        stops: [
                            .init(color: DMColor.canvas.opacity(isDark ? 0.34 : 0.22), location: 0.0),
                            .init(color: Color.clear, location: 0.22),
                            .init(color: DMColor.canvas.opacity(isDark ? 0.78 : 0.74), location: 0.68),
                            .init(color: DMColor.canvas, location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                } else if wide {
                    LinearGradient(
                        stops: [
                            .init(color: Color.black.opacity(0.06), location: 0.0),
                            .init(color: Color.clear, location: 0.34),
                            .init(color: Color.black.opacity(0.32), location: 0.64),
                            .init(color: Color.black.opacity(0.84), location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                } else {
                    LinearGradient(
                        colors: [
                            Color.clear,
                            DMColor.canvas.opacity(isDark ? 0.22 : 0.10),
                            DMColor.canvas.opacity(isDark ? 0.78 : 0.72),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - Specular Glass Rim & Cards

enum DMSpecular {
    static func colors(dark: Bool) -> [Color] {
        dark
            ? [Color.white.opacity(0.22), Color.white.opacity(0.04)]
            : [Color.white.opacity(0.90), Color.black.opacity(0.08)]
    }
}

struct DMSpecularRim: View {
    var cornerRadius: CGFloat = DMRadius.container
    var emphasized = false

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: [emphasized ? DMColor.specularTopHover : DMColor.specularTop, DMColor.specularBottom],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1
            )
            .allowsHitTesting(false)
    }
}

struct DMSpecularCapsuleRim: View {
    var emphasized = false

    var body: some View {
        Capsule(style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: [emphasized ? DMColor.specularTopHover : DMColor.specularTop, DMColor.specularBottom],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1
            )
            .allowsHitTesting(false)
    }
}

struct DMCard<Content: View>: View {
    var padding: CGFloat = DMSpacing.lg
    var radius: CGFloat = DMRadius.container
    var specularRim = true
    var tint: DMPastel? = nil
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(.ultraThinMaterial, in: shape)
            .background(DMColor.surface.opacity(0.65), in: shape)
            .overlay {
                if specularRim {
                    DMSpecularRim(cornerRadius: radius)
                } else {
                    shape.strokeBorder(DMColor.hairline, lineWidth: 1).allowsHitTesting(false)
                }
            }
    }
}

struct DMFormCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        DMCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .padding(.horizontal, DMSpacing.lg)
            .padding(.vertical, DMSpacing.xs)
        }
    }
}

struct DMHairline: View {
    var body: some View {
        Rectangle().fill(DMColor.hairline).frame(height: 1)
    }
}

// MARK: - Section Headers & Pills

struct DMSectionHeader<Accessory: View>: View {
    let title: String
    var systemImage: String? = nil
    var sticker: TrazoSticker? = nil
    var caption: String? = nil
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .center, spacing: DMSpacing.sm) {
            if let sticker {
                TrazoStickerView(sticker: sticker, size: 18)
            } else if let systemImage {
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
    init(_ title: String, systemImage: String? = nil, sticker: TrazoSticker? = nil, caption: String? = nil) {
        self.init(title: title, systemImage: systemImage, sticker: sticker, caption: caption) { EmptyView() }
    }
}

struct DMSection<Accessory: View, Content: View>: View {
    let title: String
    var systemImage: String? = nil
    var sticker: TrazoSticker? = nil
    var caption: String? = nil
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DMSpacing.sm + 2) {
            DMSectionHeader(title: title, systemImage: systemImage, sticker: sticker, caption: caption) { accessory }
            content
        }
    }
}

extension DMSection where Accessory == EmptyView {
    init(_ title: String, systemImage: String? = nil, sticker: TrazoSticker? = nil, caption: String? = nil,
         @ViewBuilder content: () -> Content) {
        self.init(title: title, systemImage: systemImage, sticker: sticker, caption: caption,
                  accessory: { EmptyView() }, content: content)
    }
}

struct DMPill: View {
    let text: String
    var systemImage: String? = nil
    var tone: DMTone = .neutral
    var monospaced = false

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).font(.system(size: 9.5, weight: .semibold))
            }
            Text(text)
                .font(monospaced ? DMFont.pillMono : DMFont.pill)
                .monospacedDigit()
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 2.5)
        .foregroundStyle(tone.foreground)
        .background(tone.fill, in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(tone.stroke, lineWidth: 1))
    }
}

struct DMStatusDot: View {
    var tone: DMTone = .neutral
    var size: CGFloat = 6
    var pulsing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "circle.fill")
            .font(.system(size: size))
            .foregroundStyle(tone.dot)
            .symbolEffect(.pulse, isActive: pulsing && !reduceMotion)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: - Aligned Form Rows

struct DMSettingRow<Control: View>: View {
    let title: String
    var caption: String? = nil
    var showsDivider = true
    @ViewBuilder var control: Control

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: DMSpacing.lg) {
                VStack(alignment: .leading, spacing: 2) {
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
            .padding(.vertical, DMSpacing.sm)
            if showsDivider { DMHairline() }
        }
    }
}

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
            .padding(.vertical, DMSpacing.xs + 2)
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

// MARK: - Hover Lift & Shimmer

struct DMHoverLiftModifier: ViewModifier {
    var cornerRadius: CGFloat = DMRadius.container
    var isActive = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func body(content: Content) -> some View {
        let lifted = hovering && isActive
        content
            .overlay {
                if lifted { DMSpecularRim(cornerRadius: cornerRadius, emphasized: true) }
            }
            .shadow(color: .black.opacity(lifted ? 0.14 : 0.03), radius: lifted ? 14 : 4, y: lifted ? 5 : 2)
            .offset(y: lifted && !reduceMotion ? -2 : 0)
            .animation(reduceMotion ? nil : DMMotion.snappy, value: lifted)
            .onHover { hovering = $0 }
    }
}

struct DMShimmerModifier: ViewModifier {
    var active = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -0.75

    func body(content: Content) -> some View {
        content
            .overlay {
                if active && !reduceMotion {
                    GeometryReader { geo in
                        let width = max(geo.size.width, 1)
                        LinearGradient(
                            colors: [.clear, DMColor.specularTop.opacity(0.45), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .frame(width: width * 0.7)
                        .offset(x: phase * width)
                    }
                    .clipped()
                    .allowsHitTesting(false)
                }
            }
            .opacity(active && reduceMotion ? 0.72 : 1)
            .onAppear {
                guard active && !reduceMotion else { return }
                withAnimation(.linear(duration: 1.45).repeatForever(autoreverses: false)) {
                    phase = 1.4
                }
            }
    }
}

extension View {
    func dmHoverLift(cornerRadius: CGFloat = DMRadius.container, isActive: Bool = true) -> some View {
        modifier(DMHoverLiftModifier(cornerRadius: cornerRadius, isActive: isActive))
    }

    func dmShimmer(active: Bool = true) -> some View {
        modifier(DMShimmerModifier(active: active))
    }
}

// MARK: - Buttons (Monotone macOS 27.1 Liquid Glass pills)

struct DMPrimaryButtonStyle: ButtonStyle {
    var large = false
    func makeBody(configuration: Configuration) -> some View {
        DMButtonBody(configuration: configuration, primary: true, large: large)
    }
}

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
            .font(.system(size: large ? 13.5 : 12.5, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, large ? 20 : 13)
            .frame(minHeight: large ? 36 : 27)
            .foregroundStyle(primary ? DMColor.ctaInk : (configuration.role == .destructive ? DMColor.danger : DMColor.ink))
            .background {
                if primary {
                    shape.fill(DMColor.ctaFill)
                } else {
                    shape.fill(.ultraThinMaterial)
                        .overlay(shape.fill(hovering ? DMColor.surfaceRaised : DMColor.surface.opacity(0.6)))
                }
            }
            .overlay {
                if primary {
                    shape.strokeBorder(DMColor.specularTop.opacity(0.3), lineWidth: 1).allowsHitTesting(false)
                } else {
                    DMSpecularCapsuleRim(emphasized: hovering)
                }
            }
            .shadow(color: .black.opacity(primary ? (hovering ? 0.16 : 0.08) : (hovering ? 0.07 : 0.02)),
                    radius: primary ? 10 : 5, y: primary ? 4 : 2)
            .opacity(isEnabled ? (configuration.isPressed ? 0.84 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : (hovering && !reduceMotion ? 1.015 : 1))
            .animation(reduceMotion ? nil : DMMotion.snappy, value: configuration.isPressed)
            .animation(reduceMotion ? nil : DMMotion.snappy, value: hovering)
            .contentShape(shape)
            .onHover { hovering = $0 }
    }
}

// MARK: - Glass Menu Controls (container-styled so macOS never strips Menu chrome)

struct DMGlassCircleMenu<MenuContent: View>: View {
    let systemImage: String
    var size: CGFloat = 34
    var badge = false
    var helpText: String? = nil
    @ViewBuilder var menuContent: () -> MenuContent

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Menu {
            menuContent()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: size >= 38 ? 13.5 : 13, weight: .semibold))
                .foregroundStyle(DMColor.ink)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(width: size, height: size)
        .background(.ultraThinMaterial, in: Circle())
        .background((hovering ? DMColor.surfaceRaised : DMColor.surface.opacity(0.65)), in: Circle())
        .overlay(
            Circle().strokeBorder(
                LinearGradient(
                    colors: [hovering ? DMColor.specularTopHover : DMColor.specularTop, DMColor.specularBottom],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1
            )
            .allowsHitTesting(false)
        )
        .overlay(alignment: .topTrailing) {
            if badge {
                Circle()
                    .fill(DMPastel.blush.ink)
                    .frame(width: 8, height: 8)
                    .offset(x: -2, y: 2)
                    .allowsHitTesting(false)
            }
        }
        .shadow(color: .black.opacity(hovering ? 0.14 : 0.08), radius: 8, y: 3)
        .scaleEffect(hovering && !reduceMotion ? 1.03 : 1.0)
        .animation(reduceMotion ? nil : DMMotion.snappy, value: hovering)
        .contentShape(Circle())
        .onHover { hovering = $0 }
        .help(helpText ?? "")
    }
}

struct DMGlassPillMenu<MenuContent: View>: View {
    let title: String
    var systemImage: String? = nil
    var height: CGFloat = 32
    var helpText: String? = nil
    @ViewBuilder var menuContent: () -> MenuContent

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = Capsule(style: .continuous)
        Menu {
            menuContent()
        } label: {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(hovering ? DMColor.ink : DMColor.inkMuted)
            .padding(.horizontal, 12)
            .frame(height: height)
            .contentShape(shape)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(height: height)
        .background(.ultraThinMaterial, in: shape)
        .background((hovering ? DMColor.surfaceRaised : DMColor.surface.opacity(0.65)), in: shape)
        .overlay(DMSpecularCapsuleRim(emphasized: hovering))
        .shadow(color: .black.opacity(hovering ? 0.10 : 0.04), radius: 6, y: 2)
        .animation(reduceMotion ? nil : DMMotion.snappy, value: hovering)
        .contentShape(shape)
        .onHover { hovering = $0 }
        .help(helpText ?? "")
    }
}

// MARK: - Sheet Chrome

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
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(DMColor.ink)
                        .frame(width: 34, height: 34)
                        .background(DMColor.surfaceRaised, in: RoundedRectangle(cornerRadius: DMRadius.element, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: DMRadius.element, style: .continuous).strokeBorder(DMColor.hairline))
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
        .background(DMColor.canvas)
    }
}

extension DMSheetHeader where Accessory == EmptyView {
    init(_ title: String, subtitle: String? = nil, systemImage: String? = nil) {
        self.init(title: title, subtitle: subtitle, systemImage: systemImage) { EmptyView() }
    }
}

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

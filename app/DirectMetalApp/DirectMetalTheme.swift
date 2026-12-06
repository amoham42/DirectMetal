import AppKit
import SwiftUI

// DirectMetal Design System — Meta Astryx token architecture (4pt spatial scale, semantic concentric
// radii, foreground/background paired emphasis, quiet elevation) dressed in a soft modern Pastel
// palette for both macOS Light Mode (porcelain cream) and Dark Mode (velvet twilight), paired with
// Apple Games Liquid Glass chrome and physical spring motion.

// MARK: - Pastel Accent Family (Astryx paired foreground/surface/border tokens)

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
        case .periwinkle: return DMColor.dynamic(light: Self.rgb(79, 95, 204), dark: Self.rgb(174, 188, 255))
        case .mint:       return DMColor.dynamic(light: Self.rgb(36, 138, 108), dark: Self.rgb(138, 226, 198))
        case .peach:      return DMColor.dynamic(light: Self.rgb(196, 98, 72), dark: Self.rgb(255, 188, 160))
        case .butter:     return DMColor.dynamic(light: Self.rgb(168, 118, 28), dark: Self.rgb(250, 222, 144))
        case .blush:      return DMColor.dynamic(light: Self.rgb(192, 82, 122), dark: Self.rgb(248, 174, 198))
        case .lavender:   return DMColor.dynamic(light: Self.rgb(122, 92, 200), dark: Self.rgb(202, 180, 255))
        }
    }

    var fill: Color {
        switch self {
        case .periwinkle: return DMColor.dynamic(light: Self.rgb(232, 237, 255, 0.92), dark: Self.rgb(142, 160, 255, 0.17))
        case .mint:       return DMColor.dynamic(light: Self.rgb(224, 247, 239, 0.92), dark: Self.rgb(124, 218, 188, 0.16))
        case .peach:      return DMColor.dynamic(light: Self.rgb(255, 236, 226, 0.92), dark: Self.rgb(255, 178, 148, 0.17))
        case .butter:     return DMColor.dynamic(light: Self.rgb(255, 245, 214, 0.92), dark: Self.rgb(248, 214, 128, 0.16))
        case .blush:      return DMColor.dynamic(light: Self.rgb(255, 232, 240, 0.92), dark: Self.rgb(246, 162, 192, 0.17))
        case .lavender:   return DMColor.dynamic(light: Self.rgb(239, 232, 255, 0.92), dark: Self.rgb(186, 162, 255, 0.17))
        }
    }

    var border: Color {
        switch self {
        case .periwinkle: return DMColor.dynamic(light: Self.rgb(184, 196, 248, 0.8), dark: Self.rgb(174, 188, 255, 0.28))
        case .mint:       return DMColor.dynamic(light: Self.rgb(166, 224, 205, 0.8), dark: Self.rgb(138, 226, 198, 0.28))
        case .peach:      return DMColor.dynamic(light: Self.rgb(246, 198, 178, 0.8), dark: Self.rgb(255, 188, 160, 0.28))
        case .butter:     return DMColor.dynamic(light: Self.rgb(242, 212, 144, 0.8), dark: Self.rgb(250, 222, 144, 0.28))
        case .blush:      return DMColor.dynamic(light: Self.rgb(244, 190, 210, 0.8), dark: Self.rgb(248, 174, 198, 0.28))
        case .lavender:   return DMColor.dynamic(light: Self.rgb(206, 192, 248, 0.8), dark: Self.rgb(202, 180, 255, 0.28))
        }
    }

    /// Deterministic pastel aura for game cards that only have a square icon.
    static func forTitle(_ title: String) -> DMPastel {
        let all = Self.allCases
        let sum = title.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        return all[abs(sum) % all.count]
    }
}

// MARK: - Core Semantic Colour Tokens (Astryx color-emphasis contract)

enum DMColor {
    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }

    // Ink (high-contrast warm charcoal in Light, soft alabaster in Dark)
    static let ink = dynamic(light: rgb(35, 32, 46), dark: rgb(247, 245, 252))
    static let inkMuted = dynamic(light: rgb(98, 92, 118), dark: rgb(182, 174, 202))
    static let inkFaint = dynamic(light: rgb(146, 138, 166), dark: rgb(128, 120, 152))

    // Pastel canvases & elevated surfaces (porcelain cream in Light, twilight plum-slate in Dark)
    static let canvas = dynamic(light: rgb(251, 248, 244), dark: rgb(25, 23, 34))
    static let surface = dynamic(light: rgb(255, 254, 252, 0.86), dark: rgb(38, 35, 52, 0.82))
    static let surfaceRaised = dynamic(light: rgb(246, 242, 252, 0.94), dark: rgb(52, 48, 70, 0.90))
    static let surfaceSolid = dynamic(light: rgb(255, 255, 255), dark: rgb(40, 37, 54))

    // Hairlines & Astryx glass rims
    static let hairline = dynamic(light: rgb(120, 108, 152, 0.14), dark: rgb(224, 216, 255, 0.11))
    static let hairlineStrong = dynamic(light: rgb(110, 96, 150, 0.26), dark: rgb(232, 224, 255, 0.24))

    // Primary interactive accent (soft periwinkle)
    static let accent = DMPastel.periwinkle.ink
    static let accentSurface = DMPastel.periwinkle.fill

    // Primary call to action (plush deep plum-ink in Light, warm porcelain white in Dark)
    static let ctaFill = dynamic(light: rgb(38, 34, 52), dark: rgb(251, 248, 244))
    static let ctaInk = dynamic(light: rgb(255, 254, 252), dark: rgb(29, 26, 42))

    // Semantic status (pastel-harmonized emerald mint, honey butter, coral blush)
    static let success = DMPastel.mint.ink
    static let warning = DMPastel.butter.ink
    static let danger = dynamic(light: rgb(206, 72, 86), dark: rgb(255, 146, 158))

    // Specular rim stops for Liquid Glass cards, floating tab bar and toasts
    static let specularTop = dynamic(light: rgb(255, 255, 255, 0.92), dark: rgb(255, 248, 255, 0.24))
    static let specularBottom = dynamic(light: rgb(120, 108, 152, 0.12), dark: rgb(255, 255, 255, 0.05))
    static let specularTopHover = dynamic(light: rgb(255, 255, 255, 0.98), dark: rgb(255, 248, 255, 0.36))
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
        case .accent: return DMPastel.periwinkle.fill
        case .success: return DMPastel.mint.fill
        case .warning: return DMPastel.butter.fill
        case .danger: return DMPastel.blush.fill
        }
    }

    var stroke: Color {
        switch self {
        case .neutral: return DMColor.hairline
        case .accent: return DMPastel.periwinkle.border
        case .success: return DMPastel.mint.border
        case .warning: return DMPastel.butter.border
        case .danger: return DMPastel.blush.border
        }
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

// MARK: - Astryx Shape, Spatial & Typography Scales

enum DMRadius {
    // Astryx semantic radius roles
    static let inner: CGFloat = 8
    static let element: CGFloat = 12
    static let container: CGFloat = 16
    static let page: CGFloat = 28

    // Existing scale aliases kept for all sheets and tests
    static let xs: CGFloat = 6
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 22

    /// Astryx concentricity formula: `max(0, outer - max(0, inset))`.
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
    static let gutter: CGFloat = 36
}

enum DMFont {
    static let eyebrow = Font.system(size: 11, weight: .semibold, design: .rounded)
    static let pill = Font.system(size: 11, weight: .semibold, design: .rounded)
    static let pillMono = Font.system(size: 10.5, weight: .medium, design: .monospaced)
    static let rowLabel = Font.system(size: 13.5, weight: .medium)
    static let rowCaption = Font.system(size: 11.5)
    static let metric = Font.system(size: 13.5, weight: .semibold).monospacedDigit()
    static let sectionTitle = Font.system(size: 20, weight: .bold, design: .rounded)
    static let pageTitle = Font.system(size: 32, weight: .bold, design: .rounded)
    static let heroTitle = Font.system(size: 34, weight: .bold, design: .rounded)
}

enum DMLayout {
    static let labelColumn: CGFloat = 148
    static let rowMinHeight: CGFloat = 32
    static let contentMaxWidth: CGFloat = 1120
    static let topChromeHeight: CGFloat = 62
}

// MARK: - Spring Motion Tokens

enum DMMotion {
    static let snappy = Animation.spring(response: 0.25, dampingFraction: 0.84)
    static let smooth = Animation.spring(response: 0.36, dampingFraction: 0.86)
    static let gentle = Animation.spring(response: 0.48, dampingFraction: 0.88)

    static func screenTransition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.985)), removal: .opacity)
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

// MARK: - Ambient Pastel Canvas & Cinematic Game Backdrop

/// Whisper-soft pastel aura painted behind the full-bleed window canvas (both Light & Dark Mode).
struct DMPastelCanvasBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        ZStack {
            DMColor.canvas
            RadialGradient(
                colors: [
                    DMPastel.lavender.fill.opacity(isDark ? 0.55 : 0.72),
                    Color.clear,
                ],
                center: .topLeading,
                startRadius: 20,
                endRadius: 560
            )
            RadialGradient(
                colors: [
                    DMPastel.peach.fill.opacity(isDark ? 0.45 : 0.65),
                    Color.clear,
                ],
                center: .topTrailing,
                startRadius: 30,
                endRadius: 540
            )
            RadialGradient(
                colors: [
                    DMPastel.mint.fill.opacity(isDark ? 0.32 : 0.48),
                    Color.clear,
                ],
                center: .bottomLeading,
                startRadius: 20,
                endRadius: 480
            )
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Lush full-bleed backdrop for Apple Games hero banners and 16:9 cards. Uses real wide banner art when
/// available, or synthesizes a rich pastel-lit ambient wash from the game's icon so every title looks vivid.
struct CinematicGameBackdrop: View {
    let entry: GameLibraryEntry
    var isHero = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let pastel = DMPastel.forTitle(entry.title)
        let secondary = DMPastel.allCases[(DMPastel.allCases.firstIndex(of: pastel)! + 2) % DMPastel.allCases.count]
        let isDark = colorScheme == .dark
        ZStack {
            LinearGradient(
                colors: [
                    pastel.fill.opacity(isDark ? 0.95 : 1.0),
                    secondary.fill.opacity(isDark ? 0.55 : 0.72),
                    DMColor.surfaceRaised,
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [
                    pastel.ink.opacity(isDark ? 0.24 : 0.16),
                    Color.clear,
                ],
                center: .topTrailing,
                startRadius: 8,
                endRadius: isHero ? 360 : 190
            )
            ArtworkImageReader(entry: entry, style: .banner) { image in
                if let image {
                    let wide = image.size.width > image.size.height * 1.15
                    if wide {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                    } else {
                        // Synthesize a dreamy pastel-tinted studio wash from square PE icons.
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .saturation(isDark ? 1.25 : 1.05)
                            .blur(radius: isHero ? 48 : 28, opaque: true)
                            .scaleEffect(1.32)
                            .opacity(isDark ? 0.65 : 0.42)
                    }
                }
            }
            if isHero {
                // Top scrim keeps floating Liquid Glass tab bar crisp; bottom scrim melts into pastel canvas.
                LinearGradient(
                    colors: [
                        DMColor.canvas.opacity(isDark ? 0.48 : 0.36),
                        Color.clear,
                        DMColor.canvas.opacity(isDark ? 0.72 : 0.66),
                        DMColor.canvas,
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                LinearGradient(
                    colors: [
                        Color.clear,
                        DMColor.canvas.opacity(isDark ? 0.35 : 0.18),
                        DMColor.canvas.opacity(isDark ? 0.88 : 0.86),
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

// MARK: - Specular Rim & Astryx Cards

enum DMSpecular {
    static func colors(dark: Bool) -> [Color] {
        dark
            ? [Color.white.opacity(0.24), Color.white.opacity(0.05)]
            : [Color.white.opacity(0.92), Color(red: 0.47, green: 0.42, blue: 0.60).opacity(0.12)]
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
            .background(tint?.fill ?? DMColor.surface, in: shape)
            .overlay {
                if let tint {
                    shape.strokeBorder(tint.border, lineWidth: 1).allowsHitTesting(false)
                } else if specularRim {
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
                TrazoStickerView(sticker: sticker, size: 22)
            } else if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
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
    var size: CGFloat = 6.5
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
            .shadow(color: .black.opacity(lifted ? 0.14 : 0.03), radius: lifted ? 14 : 4, y: lifted ? 6 : 2)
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
                            colors: [.clear, DMColor.specularTop.opacity(0.55), .clear],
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

// MARK: - Buttons (Astryx scarce emphasis: one crisp primary, one soft glass secondary)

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
            .font(.system(size: large ? 14 : 12.5, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, large ? 22 : 14)
            .frame(minHeight: large ? 38 : 28)
            .foregroundStyle(primary ? DMColor.ctaInk : (configuration.role == .destructive ? DMColor.danger : DMColor.ink))
            .background {
                if primary {
                    shape.fill(DMColor.ctaFill)
                } else {
                    shape.fill(.ultraThinMaterial)
                        .overlay(shape.fill(hovering ? DMColor.surfaceRaised.opacity(0.85) : DMColor.surface.opacity(0.65)))
                }
            }
            .overlay {
                if primary {
                    shape.strokeBorder(DMColor.specularTop.opacity(0.35), lineWidth: 1).allowsHitTesting(false)
                } else {
                    DMSpecularCapsuleRim(emphasized: hovering)
                }
            }
            .shadow(color: .black.opacity(primary ? (hovering ? 0.18 : 0.10) : (hovering ? 0.08 : 0.03)),
                    radius: primary ? 10 : 6, y: primary ? 4 : 2)
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : (hovering && !reduceMotion ? 1.02 : 1))
            .animation(reduceMotion ? nil : DMMotion.snappy, value: configuration.isPressed)
            .animation(reduceMotion ? nil : DMMotion.snappy, value: hovering)
            .contentShape(shape)
            .onHover { hovering = $0 }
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
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DMColor.accent)
                        .frame(width: 36, height: 36)
                        .background(DMPastel.periwinkle.fill, in: RoundedRectangle(cornerRadius: DMRadius.element, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: DMRadius.element, style: .continuous).strokeBorder(DMPastel.periwinkle.border))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15.5, weight: .bold, design: .rounded)).lineLimit(1)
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

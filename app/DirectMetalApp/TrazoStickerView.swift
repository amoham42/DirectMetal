import AppKit
import SwiftUI

// Bundled hand-drawn wax-crayon stickers from Trazo (https://trazo.akoder.xyz/library by Aditya Ojha).
// Used exclusively for UI accents, section badges, storefronts, empty states and toasts — never to
// replace actual Steam/Windows game icons or cover artwork.

enum TrazoSticker: String, CaseIterable, Sendable {
    case checkmark = "checkmark"
    case crownRays = "crown-rays"
    case crtMonitor = "crt-monitor"
    case exclamationMark = "exclamation-mark"
    case gameCoin = "game-coin"
    case gameCoralKey = "game-coral-key"
    case gameMintGem = "game-mint-gem"
    case gameRewardChest = "game-reward-chest"
    case gameXpBadge = "game-xp-badge"
    case headphones = "headphones"
    case heartBurst = "heart-burst"
    case lightningBolt = "lightning-bolt"
    case littleGreenAlien = "little-green-alien"
    case loopArrowOrange = "loop-arrow-orange"
    case ludoDie = "ludo-die"
    case mechanicalKeyboard = "mechanical-keyboard"
    case partyPopper = "party-popper"
    case puffyCloud = "puffy-cloud"
    case rocket = "rocket"
    case solidStar = "solid-star"
    case sparkleFour = "sparkle-four"
    case trophy = "trophy"

    var fallbackSymbol: String {
        switch self {
        case .checkmark: return "checkmark.circle.fill"
        case .crownRays: return "crown.fill"
        case .crtMonitor: return "display"
        case .exclamationMark: return "exclamationmark.triangle.fill"
        case .gameCoin: return "circle.inset.filled"
        case .gameCoralKey: return "key.fill"
        case .gameMintGem: return "diamond.fill"
        case .gameRewardChest: return "shippingbox.fill"
        case .gameXpBadge: return "checkmark.seal.fill"
        case .headphones: return "headphones"
        case .heartBurst: return "heart.fill"
        case .lightningBolt: return "bolt.fill"
        case .littleGreenAlien: return "sparkles"
        case .loopArrowOrange: return "arrow.clockwise"
        case .ludoDie: return "die.face.5.fill"
        case .mechanicalKeyboard: return "gamecontroller.fill"
        case .partyPopper: return "party.popper.fill"
        case .puffyCloud: return "cloud.fill"
        case .rocket: return "flame.fill"
        case .solidStar: return "star.fill"
        case .sparkleFour: return "sparkle"
        case .trophy: return "trophy.fill"
        }
    }
}

enum TrazoStickerLoader {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 64
        return c
    }()

    static func image(for sticker: TrazoSticker) -> NSImage? {
        let key = sticker.rawValue as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let url = resolveURL(for: sticker), let img = NSImage(contentsOf: url) else { return nil }
        cache.setObject(img, forKey: key)
        return img
    }

    static func resolveURL(for sticker: TrazoSticker) -> URL? {
        let fm = FileManager.default
        if let bundled = Bundle.main.url(forResource: sticker.rawValue, withExtension: "png", subdirectory: "Trazo"),
           fm.fileExists(atPath: bundled.path) {
            return bundled
        }
        // Dev / test / preview harness fallback: walk up from CWD and executable path.
        var roots: [URL] = [URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)]
        var probe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
        for _ in 0..<6 {
            roots.append(probe)
            probe = probe.deletingLastPathComponent()
        }
        for root in roots {
            let candidate = root.appendingPathComponent("app/DirectMetalApp/Resources/Trazo/\(sticker.rawValue).png")
            if fm.fileExists(atPath: candidate.path) { return candidate }
            let bundleCandidate = root.appendingPathComponent("Contents/Resources/Trazo/\(sticker.rawValue).png")
            if fm.fileExists(atPath: bundleCandidate.path) { return bundleCandidate }
        }
        return nil
    }
}

/// Renders a crisp Trazo hand-drawn crayon sticker (falling back to SF Symbol if unbundled).
struct TrazoStickerView: View {
    let sticker: TrazoSticker
    var size: CGFloat = 24
    var interactive = false

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let img = TrazoStickerLoader.image(for: sticker) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .shadow(color: .black.opacity(0.12), radius: max(1, size * 0.08), y: 1)
            } else {
                Image(systemName: sticker.fallbackSymbol)
                    .font(.system(size: size * 0.65, weight: .semibold))
                    .foregroundStyle(DMColor.accent)
                    .frame(width: size, height: size)
            }
        }
        .scaleEffect(interactive && hovering && !reduceMotion ? 1.12 : 1.0)
        .rotationEffect(.degrees(interactive && hovering && !reduceMotion ? -4 : 0))
        .animation(reduceMotion ? nil : DMMotion.snappy, value: hovering)
        .onHover { if interactive { hovering = $0 } }
        .accessibilityHidden(true)
    }
}

/// Pastel tile cradling a Trazo sticker (used for Storefront cards, section headers and badges).
struct TrazoStickerBadge: View {
    let sticker: TrazoSticker
    var pastel: DMPastel = .periwinkle
    var size: CGFloat = 44

    var body: some View {
        let radius = DMRadius.concentric(outer: size * 0.34, inset: 0)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            shape.fill(pastel.fill)
            shape.strokeBorder(pastel.border, lineWidth: 1)
            TrazoStickerView(sticker: sticker, size: size * 0.68, interactive: true)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Storefront & Toast sticker mappings

extension StorefrontKind {
    var trazoSticker: TrazoSticker {
        switch self {
        case .steam: return .crtMonitor
        case .epic: return .lightningBolt
        case .gog: return .puffyCloud
        case .battlenet: return .rocket
        case .ubisoft: return .gameCoralKey
        }
    }

    var pastel: DMPastel {
        switch self {
        case .steam: return .periwinkle
        case .epic: return .peach
        case .gog: return .mint
        case .battlenet: return .lavender
        case .ubisoft: return .blush
        }
    }
}

import AppKit
import BridgeCore
import SwiftUI

/// Colours for games that come without pictures. The same game always gets the same one.
enum GameTint {
    private static let tints: [(Double, Double, Double)] = [
        (0.10, 0.31, 0.33), (0.42, 0.20, 0.14), (0.15, 0.26, 0.42),
        (0.35, 0.29, 0.12), (0.17, 0.34, 0.21), (0.38, 0.16, 0.25),
    ]

    static func color(for name: String) -> Color {
        // Swift's own hash changes on every start.
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        let tint = tints[sum % tints.count]
        return Color(red: tint.0, green: tint.1, blue: tint.2)
    }
}

/// The picture behind everything. Fills the window and darkens where text sits.
struct HeroBackground: View {
    let game: LibraryGame?

    private var picture: NSImage? {
        (game?.heroImageURL ?? game?.headerImageURL).flatMap(ArtworkCache.shared.image)
    }

    var body: some View {
        GeometryReader { area in
            ZStack {
                if let picture {
                    Image(nsImage: picture)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    let tint = game.map { GameTint.color(for: $0.name) } ?? Color(red: 0.08, green: 0.36, blue: 0.38)
                    LinearGradient(
                        colors: [tint, tint.opacity(0.55)], startPoint: .topTrailing, endPoint: .bottomLeading)
                        .background(.black)
                }
            }
            .frame(width: area.size.width, height: area.size.height)
            .clipped()
            .overlay(LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.74), location: 0),
                    .init(color: .black.opacity(0.34), location: 0.38),
                    .init(color: .clear, location: 0.68),
                ], startPoint: .leading, endPoint: .trailing))
            .overlay(LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.90), location: 0),
                    .init(color: .black.opacity(0.60), location: 0.24),
                    .init(color: .clear, location: 0.56),
                ], startPoint: .bottom, endPoint: .top))
            .overlay(alignment: .top) {
                LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 90)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// The game's own logo, or its name in large type.
struct GameTitle: View {
    let game: LibraryGame

    var body: some View {
        if let logo = game.logoImageURL.flatMap(ArtworkCache.shared.image) {
            Image(nsImage: logo)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: 300, maxHeight: 120, alignment: .bottomLeading)
                .shadow(color: .black.opacity(0.45), radius: 10, y: 2)
                .accessibilityLabel(game.name)
        } else {
            Text(game.name)
                .font(.system(size: 40, weight: .bold))
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: 460, alignment: .leading)
                .shadow(color: .black.opacity(0.45), radius: 10, y: 2)
        }
    }
}

/// One cover in the strip along the bottom.
struct Poster: View {
    static let size = CGSize(width: 80, height: 120)

    let game: LibraryGame
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            cover
                .frame(width: Self.size.width, height: Self.size.height)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .opacity(isSelected || isHovered ? 1 : 0.72)
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(.white, lineWidth: 2.5)
                            .padding(-5)
                    }
                }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .help(game.name)
        .accessibilityLabel(game.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var cover: some View {
        if let picture = (game.capsuleImageURL ?? game.headerImageURL).flatMap(ArtworkCache.shared.image) {
            Image(nsImage: picture)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            GameTint.color(for: game.name)
                .overlay(alignment: .bottomLeading) {
                    Text(game.name)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(4)
                        .minimumScaleFactor(0.8)
                        .multilineTextAlignment(.leading)
                        .padding(8)
                }
        }
    }
}

#if os(iOS)
import BetterRailKit
import SwiftUI
import UIKit

/// The public themes' art, generated into `Resources/ThemeArt` as WebP (asset catalogs don't take it): the background
/// doodle's two white masks and the picker swatch. Decoded once per process.
public enum ThemeArt {
    public enum Layer: String, Sendable { case primary, secondary }

    public static func background(_ theme: AccentTheme, _ layer: Layer) -> UIImage? {
        image("theme-background-\(theme.rawValue)-\(layer.rawValue)", scale: 1)
    }

    /// The illustrated swatch (`theme-swatches/*@3x.webp`)
    public static func swatch(_ theme: AccentTheme) -> UIImage? {
        image("theme-swatch-\(theme.rawValue)", scale: 3)
    }

    nonisolated(unsafe) private static let cache = NSCache<NSString, UIImage>()

    private static func image(_ name: String, scale: CGFloat) -> UIImage? {
        if let cached = cache.object(forKey: name as NSString) { return cached }
        guard
            let url = Bundle.module.url(forResource: name, withExtension: "webp")
                ?? Bundle.module.url(forResource: name, withExtension: "webp", subdirectory: "ThemeArt"),
            let data = try? Data(contentsOf: url), let image = UIImage(data: data, scale: scale)
        else { return nil }
        cache.setObject(image, forKey: name as NSString)
        return image
    }
}

/// `theme-background.tsx`: the theme's doodle behind a screen, its two masks tinted with the theme's primary and
/// secondary colors, washed out by the screen's surface color. Put it behind the content; it draws nothing while the
/// "Background Pattern" setting is off.
public struct ThemeBackground: View {
    /// How much of the art the surface color washes out
    public enum Fade: Sendable {
        /// Full art at the top and bottom, dimmed behind a form in the middle
        case edges
        /// Dimmed everywhere, for text that sits on the background
        case uniform
        /// Full art, for content on opaque cards
        case none
    }

    public enum Surface: Sendable { case background, secondaryBackground }

    let isVisible: Bool
    let fade: Fade
    let surface: Surface

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    /// - Parameter isVisible: the `showThemeBackground` setting
    public init(isVisible: Bool, fade: Fade = .edges, surface: Surface = .background) {
        self.isVisible = isVisible
        self.fade = fade
        self.surface = surface
    }

    public var body: some View {
        if isVisible {
            ZStack {
                ZStack {
                    layer(.primary, color: theme.colors.primary)
                    layer(.secondary, color: theme.colors.secondary)
                }
                .opacity(colorScheme == .dark ? 0.16 : 0.12)
                fadeLayer
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func layer(_ layer: ThemeArt.Layer, color: DynamicColor) -> some View {
        Color.clear.overlay {
            if let image = ThemeArt.background(theme.accent, layer) {
                Image(uiImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFill()
                    .foregroundStyle(color)
            }
        }
        .clipped()
    }

    @ViewBuilder private var fadeLayer: some View {
        let color = (surface == .background ? theme.colors.background : theme.colors.secondaryBackground)
            .color(for: colorScheme)
        switch fade {
        case .none: EmptyView()
        case .uniform: color.opacity(0.5)
        case .edges:
            LinearGradient(
                stops: zip([0, 0.12, 0.3, 0.75, 0.92, 1.0], [0, 0, 0.5, 0.5, 0, 0]).map {
                    Gradient.Stop(color: color.opacity($1), location: $0)
                },
                startPoint: .top, endPoint: .bottom)
        }
    }
}
#endif

import BetterRailUI
import SwiftUI
import UIKit

/// Spike-local stand-in for the design system: the RN theme roles the mock-ups use (`themes.ts`, `accent-themes.ts`).
struct Palette {
    var background: Color
    /// Settings groups
    var secondaryBackground: Color
    /// The header color RN's legacy appearance paints: the navigation theme's `card`
    var headerBackground: Color
    var accent: Color
    var primary: Color
    var secondary: Color
    var secondaryLighter: Color
    var cardBackground: Color
    var text: Color
    var label: Color
    var dim: Color
    var separator: Color

    init(themeId: String, scheme: ColorScheme) {
        let dark = scheme == .dark
        if let definition = AccentThemes.definition(for: themeId) {
            let colors = (dark ? definition.dark : definition.light).colors
            background = colors.background.color
            secondaryBackground = colors.secondaryBackground.color
            // Themes that own their surfaces set card = background (`_layout.tsx`)
            headerBackground = colors.background.color
            accent = (colors.accentText ?? colors.primary).color
            primary = colors.primary.color
            secondary = colors.secondary.color
            secondaryLighter = colors.secondaryLighter.color
            cardBackground = colors.inputBackground.color
            text = colors.text.color
            label = colors.label.color
            dim = colors.dim.color
            separator = colors.separator.color
        } else {
            background = Color(uiColor: .secondarySystemBackground)
            secondaryBackground = Color(uiColor: .systemBackground)
            // React Navigation's DefaultTheme / DarkTheme card
            headerBackground = dark ? Color(red: 18 / 255, green: 18 / 255, blue: 18 / 255) : .white
            accent = Color(uiColor: .systemBlue)
            primary = Color(uiColor: .systemBlue)
            secondary = dark ? Color(hex: 0x6F68DF) : Color(hex: 0xFA827E)
            secondaryLighter = dark ? Color(hex: 0x464552) : Color(hex: 0xF6EAE3)
            cardBackground = dark ? Color(hex: 0x2C2C2E) : .white
            text = Color(uiColor: .label)
            label = Color(uiColor: .secondaryLabel)
            dim = Color(hex: 0x939AA4)
            separator = Color(uiColor: .separator)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }

    /// RN's `palette.orangeMuted`, the favorite star
    static let orangeMuted = Color(.sRGB, red: 251 / 255, green: 169 / 255, blue: 40 / 255, opacity: 0.8)
}

extension Font {
    /// Heebo, RN's primary font (bundled from apps/mobile/assets/fonts)
    static func spikeHeebo(_ size: CGFloat, _ weight: Weight = .regular, relativeTo style: TextStyle = .body) -> Font {
        let name =
            switch weight {
            case .bold, .heavy, .black, .semibold: "Heebo-Bold"
            case .medium: "Heebo-Medium"
            default: "Heebo-Regular"
            }
        return .custom(name, size: size, relativeTo: style)
    }
}

extension EnvironmentValues {
    @Entry var themeId: String = "default"
}

/// Reads the palette for the current theme and color scheme.
struct Themed<Content: View>: View {
    @Environment(\.themeId) private var themeId
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder var content: (Palette) -> Content

    var body: some View {
        content(Palette(themeId: themeId, scheme: colorScheme))
    }
}

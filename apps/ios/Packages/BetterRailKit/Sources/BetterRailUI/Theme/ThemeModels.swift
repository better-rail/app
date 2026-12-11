import SwiftUI

/// A theme color as generated from the RN tokens (0xAARRGGBB, sRGB).
public struct ThemeColor: Sendable, Hashable {
    public var argb: UInt32

    public init(argb: UInt32) {
        self.argb = argb
    }

    public var color: Color {
        let channel = { (shift: UInt32) in Double((argb >> shift) & 0xFF) / 255 }
        return Color(.sRGB, red: channel(16), green: channel(8), blue: channel(0), opacity: channel(24))
    }
}

/// The colors an accent theme replaces (`accent-themes.ts`: accents + surfaces).
public struct ThemeColors: Sendable, Hashable {
    public var primary: ThemeColor
    public var primaryLighter: ThemeColor
    public var primaryDarker: ThemeColor
    public var secondary: ThemeColor
    public var secondaryLighter: ThemeColor
    public var link: ThemeColor
    public var background: ThemeColor
    public var secondaryBackground: ThemeColor
    public var tertiaryBackground: ThemeColor
    public var modalBackground: ThemeColor
    public var inputBackground: ThemeColor
    public var inputPlaceholderBackground: ThemeColor
    public var text: ThemeColor
    public var label: ThemeColor
    public var placeholder: ThemeColor
    public var separator: ThemeColor
    public var dim: ThemeColor
    public var dimmer: ThemeColor
    /// Text and icons in the accent color; falls back to primary
    public var accentText: ThemeColor?
}

public struct ThemeAppearance: Sendable, Hashable {
    public var colors: ThemeColors
    /// Delay badges and delayed times, in place of the standard red
    public var delay: ThemeColor?
}

/// A single-weight theme font for headings or labels.
public struct ThemeFont: Sendable, Hashable {
    /// PostScript name, for `Font.custom`
    public var name: String
    /// Used when the font isn't bundled (the licensed Tel Aviv fonts)
    public var fallbackName: String?
    /// Shrinks wide fonts to take Heebo's space
    public var scale: Double
}

/// A display font for route times, sized against Heebo's 24pt route card times.
public struct ThemeTimeFont: Sendable, Hashable {
    /// PostScript name, for `Font.custom`
    public var name: String
    /// Used when the font isn't bundled (the licensed Tel Aviv fonts)
    public var fallbackName: String?
    public var size: Double
    public var letterSpacing: Double
    /// Wider than Heebo, so the route card shortens its dashed lines
    public var compact: Bool
}

public struct ThemeDefinition: Sendable, Hashable {
    public var light: ThemeAppearance
    public var dark: ThemeAppearance
    public var timeFont: ThemeTimeFont?
    public var headingFont: ThemeFont?
    public var subheadingFont: ThemeFont?
    public var stopNameFont: ThemeFont?
    public var labelFont: ThemeFont?
    public var buttonFont: ThemeFont?
}

/// The public accent themes (default, Tel Aviv, Jerusalem, Haifa); the table is generated into `Generated/AccentThemes.swift`.
public enum AccentThemes {
    /// nil for the default theme, which keeps the system colors. Unknown ids (RN's hidden themes) fall back to default.
    public static func definition(for id: String) -> ThemeDefinition? { definitions[id] }
}

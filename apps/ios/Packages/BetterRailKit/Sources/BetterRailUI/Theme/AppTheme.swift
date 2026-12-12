import BetterRailKit
import SwiftUI

/// Which theme font a piece of text takes (`theme-fonts.ts`); `body` is always Heebo.
public enum ThemeFontRole: Sendable, Hashable {
    case body, heading, subheading, stopName, label, button
}

/// A text preset's metrics (`text.tsx`): Heebo's size and weight, or the theme font at `size × scale`.
public struct TextPresetSpec {
    public var size: CGFloat
    public var weight: Font.Weight
    public var role: ThemeFontRole
    public var color: KeyPath<SemanticColors, DynamicColor>
}

/// A theme font as this build can draw it: without the licensed Tel Aviv fonts, Heebo Bold at its own size.
public struct ResolvedThemeFont: Sendable, Hashable {
    public var name: String
    public var scale: CGFloat
}

/// A theme's route time font, resolved like `ResolvedThemeFont`.
public struct ResolvedTimeFont: Sendable, Hashable {
    public var name: String
    public var size: CGFloat
    public var letterSpacing: CGFloat
    /// Wider than Heebo, so the route card shortens its dashed lines
    public var compact: Bool
}

/// The resolved look: an accent theme's colors and fonts on top of the base tokens (`apply-accent-theme.ts`), plus the
/// color scheme setting. Read it with `@Environment(\.appTheme)`; set it with `.appTheme(_:colorScheme:)`.
public struct AppTheme: Sendable, Hashable {
    public var accent: AccentTheme
    public var colorSchemePreference: ColorSchemePreference
    public var colors: SemanticColors
    /// Set while a theme with its own colors is applied
    public var hasOwnColors: Bool
    /// Delay badges and delayed times, in place of the standard red; nil keeps the standard look
    public var delay: DynamicColor?
    public var timeFont: ResolvedTimeFont?
    var fonts: [ThemeFontRole: ResolvedThemeFont]

    public static let `default` = AppTheme(accent: .default)

    public init(accent: AccentTheme, colorScheme: ColorSchemePreference = .automatic) {
        self.accent = accent
        colorSchemePreference = colorScheme
        let definition = AccentThemes.definition(for: accent.rawValue)
        colors = definition.map { SemanticColors.base.applying($0) } ?? .base
        hasOwnColors = definition != nil
        delay = definition.flatMap { def in
            guard def.light.delay != nil || def.dark.delay != nil else { return nil }
            let fallback = SemanticColors.base.destroy
            return DynamicColor(
                light: def.light.delay.map { .argb($0.argb) } ?? fallback.light,
                dark: def.dark.delay.map { .argb($0.argb) } ?? fallback.dark)
        }
        timeFont = definition?.timeFont.map(Self.resolve)
        var fonts: [ThemeFontRole: ResolvedThemeFont] = [:]
        if let definition {
            let roles: [(ThemeFontRole, ThemeFont?)] = [
                (.heading, definition.headingFont), (.subheading, definition.subheadingFont),
                (.stopName, definition.stopNameFont), (.label, definition.labelFont), (.button, definition.buttonFont),
            ]
            for case let (role, font?) in roles { fonts[role] = Self.resolve(font) }
        }
        self.fonts = fonts
    }

    /// A stored theme id; ids the native app doesn't ship (RN's hidden themes) fall back to default
    public init(themeId: String, colorScheme: ColorSchemePreference = .automatic) {
        self.init(accent: AccentTheme(rawValue: themeId) ?? .default, colorScheme: colorScheme)
    }

    /// For `.preferredColorScheme`; nil follows the system
    public var preferredColorScheme: ColorScheme? {
        switch colorSchemePreference {
        case .automatic: nil
        case .light: .light
        case .dark: .dark
        }
    }

    // MARK: Fonts (`theme-fonts.ts`)

    /// The theme sets its own font for `role` (RN's `skin.labelFont` and siblings)
    public func hasFont(_ role: ThemeFontRole) -> Bool { fonts[role] != nil }

    /// The theme's font for `role`, or Heebo at `weight`
    public func font(_ role: ThemeFontRole, size: CGFloat, weight: Font.Weight, relativeTo style: Font.TextStyle? = nil) -> Font {
        guard let font = fonts[role] else { return .heebo(size, weight: weight, relativeTo: style) }
        return .bundled(font.name, size: size * font.scale, relativeTo: style ?? .closest(to: size))
    }

    /// Screen titles and the planner's station names
    public func headingFont(size: CGFloat, weight: Font.Weight = .bold, relativeTo style: Font.TextStyle? = nil) -> Font {
        font(.heading, size: size, weight: weight, relativeTo: style)
    }

    /// Station names in lists and section titles
    public func subheadingFont(size: CGFloat, weight: Font.Weight = .bold, relativeTo style: Font.TextStyle? = nil) -> Font {
        font(.subheading, size: size, weight: weight, relativeTo: style)
    }

    /// Passing stops on route details
    public func stopNameFont(size: CGFloat, weight: Font.Weight = .semibold, relativeTo style: Font.TextStyle? = nil) -> Font {
        font(.stopName, size: size, weight: weight, relativeTo: style)
    }

    /// Field labels and values, and the departure/arrival labels
    public func labelFont(size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle? = nil) -> Font {
        font(.label, size: size, weight: weight, relativeTo: style)
    }

    /// Button titles
    public func buttonFont(size: CGFloat, weight: Font.Weight = .bold, relativeTo style: Font.TextStyle? = nil) -> Font {
        font(.button, size: size, weight: weight, relativeTo: style)
    }

    /// Route times: Heebo at `size`, or the theme's time font, whose size is set against Heebo's 24pt
    public func routeTimeFont(size: CGFloat = 24, weight: Font.Weight = .bold, relativeTo style: Font.TextStyle? = nil) -> Font {
        guard let timeFont else { return .heebo(size, weight: weight, relativeTo: style) }
        return .bundled(timeFont.name, size: timeFont.size * size / 24, relativeTo: style ?? .closest(to: size))
    }

    public func font(_ preset: TextPreset, relativeTo style: Font.TextStyle? = nil) -> Font {
        let spec = preset.spec
        return font(spec.role, size: spec.size, weight: spec.weight, relativeTo: style)
    }

    // Without the licensed font, Heebo Bold keeps its own size and width (as on Android)
    private static func resolve(_ font: ThemeFont) -> ResolvedThemeFont {
        if BetterRailFonts.isAvailable(font.name) { return ResolvedThemeFont(name: font.name, scale: font.scale) }
        return ResolvedThemeFont(name: font.fallbackName ?? FontName.heebo(.bold), scale: 1)
    }

    private static func resolve(_ font: ThemeTimeFont) -> ResolvedTimeFont {
        if BetterRailFonts.isAvailable(font.name) {
            return ResolvedTimeFont(name: font.name, size: font.size, letterSpacing: font.letterSpacing, compact: font.compact)
        }
        return ResolvedTimeFont(name: font.fallbackName ?? FontName.heebo(.bold), size: 24, letterSpacing: 0, compact: false)
    }
}

extension SemanticColors {
    /// An accent theme's colors over the base ones. Themes without their own accentText use their primary, so a
    /// theme's primary never leaks the system blue.
    public func applying(_ definition: ThemeDefinition) -> SemanticColors {
        let (l, d) = (definition.light.colors, definition.dark.colors)
        func pair(_ key: KeyPath<ThemeColors, ThemeColor>) -> DynamicColor {
            DynamicColor(light: .argb(l[keyPath: key].argb), dark: .argb(d[keyPath: key].argb))
        }
        var colors = self
        colors.primary = pair(\.primary)
        colors.primaryLighter = pair(\.primaryLighter)
        colors.primaryDarker = pair(\.primaryDarker)
        colors.secondary = pair(\.secondary)
        colors.secondaryLighter = pair(\.secondaryLighter)
        colors.link = pair(\.link)
        colors.background = pair(\.background)
        colors.secondaryBackground = pair(\.secondaryBackground)
        colors.tertiaryBackground = pair(\.tertiaryBackground)
        colors.modalBackground = pair(\.modalBackground)
        colors.inputBackground = pair(\.inputBackground)
        colors.inputPlaceholderBackground = pair(\.inputPlaceholderBackground)
        colors.text = pair(\.text)
        colors.label = pair(\.label)
        colors.placeholder = pair(\.placeholder)
        colors.separator = pair(\.separator)
        colors.dim = pair(\.dim)
        colors.dimmer = pair(\.dimmer)
        colors.accentText = DynamicColor(
            light: .argb((l.accentText ?? l.primary).argb), dark: .argb((d.accentText ?? d.primary).argb))
        return colors
    }
}

extension EnvironmentValues {
    @Entry public var appTheme: AppTheme = .default
}

extension View {
    /// Applies the rider's theme and color scheme setting to this hierarchy
    /// No root tint: RN leaves native controls in the system colors and tints only some (e.g. the ride date picker)
    public func appTheme(_ accent: AccentTheme, colorScheme: ColorSchemePreference) -> some View {
        appTheme(AppTheme(accent: accent, colorScheme: colorScheme))
    }

    public func appTheme(_ theme: AppTheme) -> some View {
        environment(\.appTheme, theme).preferredColorScheme(theme.preferredColorScheme)
    }

    /// RN's `<Text preset>`: the preset's font and color, with Dynamic Type capped at RN's `maxFontSizeMultiplier`
    public func textPreset(_ preset: TextPreset) -> some View {
        modifier(TextPresetModifier(preset: preset))
    }
}

private struct TextPresetModifier: ViewModifier {
    let preset: TextPreset
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
            .font(theme.font(preset))
            .foregroundStyle(theme.colors[keyPath: preset.spec.color])
            .dynamicTypeSize(...Typography.maxDynamicTypeSize)
    }
}

#Preview("Text presets") {
    let accents = AccentTheme.allCases
    ScrollView {
        VStack(alignment: .leading, spacing: Spacing[4]) {
            ForEach(accents, id: \.self) { accent in
                let theme = AppTheme(accent: accent)
                VStack(alignment: .leading, spacing: Spacing[1]) {
                    ForEach(TextPreset.allCases, id: \.self) { preset in
                        Text(verbatim: "\(preset.rawValue) תל אביב 12:45").textPreset(preset)
                    }
                    Text(verbatim: "12:45").font(theme.routeTimeFont())
                }
                .padding(Spacing[4])
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.colors.background)
                .environment(\.appTheme, theme)
            }
        }
    }
}

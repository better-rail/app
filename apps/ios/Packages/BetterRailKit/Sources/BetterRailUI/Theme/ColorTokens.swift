import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// The UIKit system colors RN reaches through `PlatformColor` (`themes.ts`). iOS resolves them live, so they follow
/// the OS (contrast, iOS releases) exactly as RN does; watchOS and macOS use their iOS 18 values.
public enum SystemColor: String, Sendable, Hashable, CaseIterable {
    case systemBackground, secondarySystemBackground, tertiarySystemBackground
    case label, secondaryLabel, placeholderText, separator, link
    case systemBlue, systemGreen, systemRed, systemYellow
    case systemGray2, systemGray3, systemGray4

    /// Light and dark values off iOS (0xAARRGGBB)
    var fallback: (light: UInt32, dark: UInt32) {
        switch self {
        case .systemBackground: (0xFFFFFFFF, 0xFF000000)
        case .secondarySystemBackground: (0xFFF2F2F7, 0xFF1C1C1E)
        case .tertiarySystemBackground: (0xFFFFFFFF, 0xFF2C2C2E)
        case .label: (0xFF000000, 0xFFFFFFFF)
        case .secondaryLabel: (0x993C3C43, 0x99EBEBF5)
        case .placeholderText: (0x4C3C3C43, 0x4CEBEBF5)
        case .separator: (0x4A3C3C43, 0x99545458)
        case .link: (0xFF007AFF, 0xFF0984FF)
        case .systemBlue: (0xFF007AFF, 0xFF0A84FF)
        case .systemGreen: (0xFF34C759, 0xFF30D158)
        case .systemRed: (0xFFFF3B30, 0xFFFF453A)
        case .systemYellow: (0xFFFFCC00, 0xFFFFD60A)
        case .systemGray2: (0xFFAEAEB2, 0xFF636366)
        case .systemGray3: (0xFFC7C7CC, 0xFF48484A)
        case .systemGray4: (0xFFD1D1D6, 0xFF3A3A3C)
        }
    }

    #if os(iOS)
    var uiColor: UIColor {
        switch self {
        case .systemBackground: .systemBackground
        case .secondarySystemBackground: .secondarySystemBackground
        case .tertiarySystemBackground: .tertiarySystemBackground
        case .label: .label
        case .secondaryLabel: .secondaryLabel
        case .placeholderText: .placeholderText
        case .separator: .separator
        case .link: .link
        case .systemBlue: .systemBlue
        case .systemGreen: .systemGreen
        case .systemRed: .systemRed
        case .systemYellow: .systemYellow
        case .systemGray2: .systemGray2
        case .systemGray3: .systemGray3
        case .systemGray4: .systemGray4
        }
    }
    #endif
}

/// One appearance's value of a color role: a fixed sRGB color or a system color.
public enum ColorToken: Sendable, Hashable {
    case argb(UInt32)
    case system(SystemColor)

    /// The color for `scheme`; a system color still adapts on iOS (contrast, elevation)
    public func color(for scheme: ColorScheme) -> Color {
        switch self {
        case .argb(let argb):
            return ThemeColor(argb: argb).color
        case .system(let system):
            #if os(iOS)
            return Color(uiColor: system.uiColor)
            #else
            return ThemeColor(argb: scheme == .dark ? system.fallback.dark : system.fallback.light).color
            #endif
        }
    }

    #if os(iOS)
    var uiColor: UIColor {
        switch self {
        case .argb(let argb): UIColor(ThemeColor(argb: argb).color)
        case .system(let system): system.uiColor
        }
    }
    #endif
}

/// A color role's light and dark values. Use it as a `ShapeStyle` (`.foregroundStyle(theme.colors.text)`), which
/// follows the environment's color scheme, or take `color` where an API needs a `Color`.
public struct DynamicColor: Sendable, Hashable {
    public var light: ColorToken
    public var dark: ColorToken

    public init(light: ColorToken, dark: ColorToken) {
        self.light = light
        self.dark = dark
    }

    public init(_ token: ColorToken) {
        self.init(light: token, dark: token)
    }

    public func color(for scheme: ColorScheme) -> Color {
        (scheme == .dark ? dark : light).color(for: scheme)
    }

    /// A `Color` that adapts to the trait collection it's drawn in (always dark on watchOS)
    public var color: Color {
        #if os(iOS)
        let light = light, dark = dark
        return Color(
            uiColor: UIColor { traits in
                (traits.userInterfaceStyle == .dark ? dark : light).uiColor.resolvedColor(with: traits)
            })
        #elseif os(watchOS)
        return color(for: .dark)
        #else
        return color(for: .light)
        #endif
    }
}

extension DynamicColor: ShapeStyle {
    public func resolve(in environment: EnvironmentValues) -> Color {
        color(for: environment.colorScheme)
    }
}

extension ThemeColor: ShapeStyle {
    public func resolve(in environment: EnvironmentValues) -> Color { color }
}

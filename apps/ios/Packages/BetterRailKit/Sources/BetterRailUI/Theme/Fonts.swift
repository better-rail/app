import CoreText
import Foundation
import SwiftUI

/// Registers the fonts bundled in this package (`Fonts/`, copied from `apps/mobile/assets/fonts` by the generator) for
/// the current process, so the app and every extension can use them without `UIAppFonts`.
public enum BetterRailFonts {
    /// Registers once; later calls return at once. The `Font` helpers call it too.
    public static func register() {
        _ = available
    }

    /// Whether a font with this PostScript name is registered (false for the licensed fonts when a build lacks them)
    public static func isAvailable(_ postScriptName: String) -> Bool {
        available.contains(postScriptName)
    }

    // A static let runs once, thread-safely
    private static let available: Set<String> = {
        guard let directory = Bundle.module.url(forResource: "Fonts", withExtension: nil),
            let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)
        else { return [] }
        var names = Set<String>()
        for case let url as URL in files where ["ttf", "otf"].contains(url.pathExtension.lowercased()) {
            // Fails harmlessly when the font is already registered (e.g. by the app's Info.plist)
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] ?? []
            for descriptor in descriptors {
                guard let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String else { continue }
                // Checks that CoreText now resolves the name instead of substituting a system font
                if CTFontCopyPostScriptName(CTFontCreateWithName(name as CFString, 12, nil)) as String == name {
                    names.insert(name)
                }
            }
        }
        return names
    }()
}

/// PostScript names of the bundled fonts.
public enum FontName {
    public static let suezOne = "SuezOne-Regular"
    public static let secularOne = "SecularOne-Regular"

    /// Heebo's cut for a weight. Heebo has no SemiBold: Medium is what RN's iOS font matching picks for 600.
    public static func heebo(_ weight: Font.Weight) -> String {
        switch weight {
        case .ultraLight, .thin: "Heebo-Thin"
        case .light: "Heebo-Light"
        case .medium, .semibold: "Heebo-Medium"
        case .bold: "Heebo-Bold"
        case .heavy: "Heebo-ExtraBold"
        case .black: "Heebo-Black"
        default: "Heebo-Regular"
        }
    }
}

extension Font.TextStyle {
    /// The text style whose default size is closest to `size`, so a custom font scales along a fitting curve
    public static func closest(to size: CGFloat) -> Font.TextStyle {
        let sizes: [(Font.TextStyle, CGFloat)] = [
            (.caption2, 11), (.caption, 12), (.footnote, 13), (.subheadline, 15), (.callout, 16), (.body, 17),
            (.title3, 20), (.title2, 22), (.title, 28), (.largeTitle, 34),
        ]
        return sizes.min { abs($0.1 - size) < abs($1.1 - size) }!.0
    }
}

extension Font {
    /// A bundled font by PostScript name that scales with Dynamic Type
    public static func bundled(_ postScriptName: String, size: CGFloat, relativeTo style: Font.TextStyle? = nil) -> Font {
        BetterRailFonts.register()
        return .custom(postScriptName, size: size, relativeTo: style ?? .closest(to: size))
    }

    /// Heebo, the app's primary font
    public static func heebo(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle? = nil) -> Font {
        bundled(FontName.heebo(weight), size: size, relativeTo: style)
    }
}

extension Typography {
    /// Body text's size at each Dynamic Type size
    private static let bodySizes: [(DynamicTypeSize, Double)] = [
        (.xSmall, 14), (.small, 15), (.medium, 16), (.large, 17), (.xLarge, 19), (.xxLarge, 21), (.xxxLarge, 23),
        (.accessibility1, 28), (.accessibility2, 33), (.accessibility3, 40), (.accessibility4, 47), (.accessibility5, 53),
    ]

    /// The largest Dynamic Type size within RN's `maxFontSizeMultiplier` (body text grows 17 → 21pt at xxLarge)
    public static var maxDynamicTypeSize: DynamicTypeSize {
        bodySizes.last { $0.1 / 17 <= maxFontSizeMultiplier }?.0 ?? .large
    }

    /// RN's `fontScale`: body text's size relative to the default (1 at `.large`)
    public static func fontScale(_ size: DynamicTypeSize) -> CGFloat {
        (bodySizes.first { $0.0 == size }?.1 ?? 17) / 17
    }
}

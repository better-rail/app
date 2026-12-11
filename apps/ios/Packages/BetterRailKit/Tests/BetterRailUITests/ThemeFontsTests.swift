import BetterRailKit
import SwiftUI
import Testing

@testable import BetterRailUI

struct ThemeFontsTests {
    // Catches a font missing from the package's resources or a wrong PostScript name in the generator's table
    @Test func everyBundledThemeFontRegisters() {
        let heebo: [Font.Weight] = [.thin, .light, .regular, .medium, .bold, .heavy, .black]
        let themeFonts = AccentThemes.definitions.values.flatMap { def in
            [def.headingFont, def.subheadingFont, def.stopNameFont, def.labelFont, def.buttonFont]
                .compactMap { $0.map { $0.fallbackName ?? $0.name } } + [def.timeFont.map { $0.fallbackName ?? $0.name }].compactMap(\.self)
        }
        for name in heebo.map(FontName.heebo) + themeFonts {
            #expect(BetterRailFonts.isAvailable(name), "\(name) isn't registered")
        }
    }

    @Test func licensedFontsFallBackToHeeboBold() throws {
        let theme = AppTheme(accent: .telAviv)
        let heading = try #require(theme.fonts[.heading])
        if BetterRailFonts.isAvailable("TelAviv-BrutalistBold") {
            #expect(heading == ResolvedThemeFont(name: "TelAviv-BrutalistBold", scale: 0.85))
        } else {
            #expect(heading == ResolvedThemeFont(name: "Heebo-Bold", scale: 1))
            #expect(theme.timeFont == ResolvedTimeFont(name: "Heebo-Bold", size: 24, letterSpacing: 0, compact: false))
        }
    }
}

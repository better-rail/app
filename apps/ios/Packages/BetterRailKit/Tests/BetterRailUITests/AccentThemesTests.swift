import BetterRailKit
import Testing

@testable import BetterRailUI

struct AccentThemesTests {
    // The kit's settings and the legacy import use AccentTheme; the generated ids must list the same themes
    @Test func kitThemesMatchTheGeneratedIds() {
        #expect(AccentTheme.allCases.map(\.rawValue) == AccentThemes.ids)
    }
}

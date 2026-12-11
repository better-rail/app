import BetterRailKit
import SwiftUI

// What a screen reads besides `AppEnvironment` and `Router` (see `App/Screens/README.md`). `AppRoot` sets both from
// the app language; previews set them directly.
extension EnvironmentValues {
    /// The app's language: station names, durations and other text built in code
    @Entry var appLanguage: AppLanguage = .hebrew
    /// RN's `use12HourClock`, resolved per launch
    @Entry var uses12HourClock = false
}

extension View {
    /// Sets the language-dependent environment values for `language`
    func appLanguage(_ language: AppLanguage) -> some View {
        environment(\.appLanguage, language)
            .environment(\.uses12HourClock, language.uses12HourClock)
            .environment(\.locale, language.locale)
            .environment(\.layoutDirection, language.layoutDirection)
    }
}

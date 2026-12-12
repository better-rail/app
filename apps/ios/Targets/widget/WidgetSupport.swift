import BetterRailKit
import SwiftUI
import WidgetKit

/// The widget's language, stations and clock. The extension follows the app's per-app language through its own
/// localizations (`Localizable.xcstrings`).
enum WidgetEnvironment {
    static let stations: Stations = (try? Stations.bundled.get()) ?? Stations([])

    static var language: AppLanguage { AppLanguage(languageCode: Bundle.main.preferredLocalizations.first) }

    static var uses12HourClock: Bool {
        ClockFormat.uses12HourClock(
            appLanguage: language, deviceLanguageCode: Locale.preferredLanguages.first,
            deviceUses24HourClock: ClockFormat.deviceUses24HourClock())
    }

    static func station(_ id: String) -> WidgetStation {
        WidgetStation(id: id, name: stations[id]?.name(in: language) ?? "")
    }

    static func stationName(_ id: Int) -> String { stations[id]?.name(in: language) ?? "" }

    /// Israel time; `showPeriod: false` drops the AM/PM suffix where space is tight
    static func time(_ date: Date, showPeriod: Bool = true) -> String {
        let text = ClockFormat.time(date, use12Hour: uses12HourClock)
        guard !showPeriod, let space = text.firstIndex(of: " ") else { return text }
        return String(text[..<space])
    }
}

/// A station as the widget shows it, named in the widget's language
struct WidgetStation: Hashable {
    let id: String
    let name: String
}

/// The station name up to its " - " suffix, for the small widget
func formatStationName(_ stationName: String, _ shouldTruncate: Bool = true) -> String {
    guard shouldTruncate, let hyphen = stationName.firstIndex(of: "-"), hyphen > stationName.startIndex else {
        return stationName
    }
    return String(stationName[..<stationName.index(before: hyphen)])
}

/// Tomorrow's trains show only within the next 23 hours
func shouldShowUpcomingTrain(_ isTomorrow: Bool, _ departure: Date, now: Date = .now) -> Bool {
    guard isTomorrow else { return true }
    return departure <= now.addingTimeInterval(23 * 60 * 60)
}

extension Text {
    func preferredFont(size: CGFloat) -> Text {
        // The Hebrew font renders smaller than the English system font
        font(.system(size: WidgetEnvironment.language == .hebrew ? size + 1 : size))
    }

    func heavyWide() -> Text {
        fontWeight(.heavy).fontWidth(Font.Width(0.1))
    }
}

extension Font {
    static var subheadline2: Font { .system(size: 14.0) }
}

extension View {
    /// Applies the transform when the condition holds
    @ViewBuilder func `if`<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
        if condition { transform(self) } else { self }
    }

    func widgetBackground(_ content: some View) -> some View {
        containerBackground(for: .widget) { content }
    }

    func widgetBackground(_ color: Color) -> some View {
        containerBackground(color, for: .widget)
    }
}

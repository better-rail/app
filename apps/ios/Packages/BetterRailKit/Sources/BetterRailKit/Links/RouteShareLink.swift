import Foundation

/// A route's share link and the preview it unfurls into. The link is the journey's page on the
/// website; its Open Graph image (`apps/web/src/lib/og/hero.ts`) is what chat apps show, so the share sheet draws the
/// same content to preview it.
public struct RouteShareLink: Sendable, Hashable {
    /// The website only speaks Hebrew and English: every other app language gets the English page and picture
    public enum PageLocale: String, Sendable {
        case hebrew = "he", english = "en"

        public var isRightToLeft: Bool { self == .hebrew }
    }

    public var url: URL
    public var locale: PageLocale
    public var originId: String
    public var origin: String
    public var destination: String
    /// "Sunday 13 December" / "יום ראשון, 13 בדצמבר", as the picture's caption
    public var date: String
    /// "Tel Aviv - Savidor Center to Tel Aviv - HaShalom" / "מתל אביב - סבידור מרכז לתל אביב - השלום"
    public var routePhrase: String
    /// "Origin → Destination" (← in Hebrew), the unfurled link's title line; in the page's language like the card
    public var title: String
    /// `HH:mm`, always 24-hour like the picture
    public var departure: String
    public var arrival: String

    /// nil unless both stations exist and differ
    public static func make(
        route: RouteItem, originId: String, destinationId: String, language: AppLanguage, stations: Stations
    ) -> RouteShareLink? {
        guard let origin = stations[originId], let destination = stations[destinationId], originId != destinationId,
            let url = URL(
                string: WebLinks.routeURL(
                    originId: originId, destinationId: destinationId, time: route.departureTime,
                    trainNumbers: route.trainNumbers, viaStationId: route.viaStationId, language: language))
        else { return nil }
        let locale: PageLocale = language == .hebrew ? .hebrew : .english
        let nameLanguage: AppLanguage = locale == .hebrew ? .hebrew : .english
        let from = origin.name(in: nameLanguage)
        let to = destination.name(in: nameLanguage)
        return RouteShareLink(
            url: url, locale: locale, originId: originId, origin: from, destination: to,
            date: dayDate(route.departureTime, locale: locale),
            routePhrase: locale == .hebrew ? "מ\(from) ל\(to)" : "\(from) to \(to)",
            title: locale == .hebrew ? "\(from) ← \(to)" : "\(from) → \(to)",
            departure: ClockFormat.time(route.departureTime, use12Hour: false),
            arrival: ClockFormat.time(route.arrivalTime, use12Hour: false))
    }

    /// The web's `formatDayDate`: `Intl.DateTimeFormat` with a long weekday, day and month, on Israel's clock
    static func dayDate(_ date: Date, locale: PageLocale) -> String {
        let formatter = DateFormatter()
        formatter.calendar = IsraelTime.calendar
        formatter.timeZone = IsraelTime.timeZone
        formatter.locale = Locale(identifier: locale == .hebrew ? "he-IL" : "en-GB")
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return formatter.string(from: date)
    }
}

import Foundation

/// The Handoff activity a focused screen publishes (`website-handoff.tsx`): its better-rail.co.il page, so another
/// device continues the same journey. Eligible for Handoff, not for search; revoke it when the screen loses focus.
public struct WebsiteActivity: Sendable, Hashable {
    /// expo-router's indexed route type (`<bundle id>.expo.index_route`), listed in `NSUserActivityTypes`
    public static let activityType = "il.co.better-rail.expo.index_route"

    public var title: String
    public var webpageURL: URL

    /// The page again, for receivers that read it from `userInfo` (RN's launch Handoff did)
    public var userInfo: [String: String] { ["href": webpageURL.absoluteString] }

    public init(title: String, webpageURL: URL) {
        self.title = title
        self.webpageURL = webpageURL
    }

    /// The planner's (`WebsiteHomeHandoff`).
    public static func home(language: AppLanguage) -> WebsiteActivity? {
        URL(string: WebLinks.homeURL(language: language)).map { WebsiteActivity(title: "Better Rail", webpageURL: $0) }
    }

    /// A journey's page, titled "Origin → Destination" (← in right-to-left languages); nil unless both stations exist
    /// and differ. Route details pass the route's departure, train numbers and change station.
    public static func route(
        originId: String, destinationId: String, time: Date, trainNumbers: [Int] = [], viaStationId: String? = nil,
        language: AppLanguage, stations: Stations
    ) -> WebsiteActivity? {
        guard let origin = stations[originId], let destination = stations[destinationId], originId != destinationId
        else { return nil }
        let url = WebLinks.routeURL(
            originId: originId, destinationId: destinationId, time: time, trainNumbers: trainNumbers,
            viaStationId: viaStationId, language: language
        )
        let arrow = language == .hebrew || language == .arabic ? "←" : "→"
        let title = "\(origin.name(in: language)) \(arrow) \(destination.name(in: language))"
        return URL(string: url).map { WebsiteActivity(title: title, webpageURL: $0) }
    }

    /// The route list publishes the day at its top (`day`, any time in it; nil before one shows) at the searched hour
    /// and minute, so the link reopens the day the rider scrolled to.
    public static func routeListTime(day: Date?, searchTime: Date) -> Date {
        let calendar = IsraelTime.calendar
        let clock = calendar.dateComponents([.hour, .minute], from: searchTime)
        var components = calendar.dateComponents([.year, .month, .day], from: day ?? searchTime)
        components.hour = clock.hour
        components.minute = clock.minute
        return calendar.date(from: components) ?? searchTime
    }
}

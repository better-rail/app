import Foundation

/// A shared routes page's journey (`WebsiteRoute` in `web-links.ts`).
public struct WebsiteRoute: Sendable, Hashable {
    public var originId: String
    public var destinationId: String
    public var time: Date
    /// Train numbers joined with "-", which opens that route's details
    public var trip: String?
    public var viaStationId: String?

    public init(originId: String, destinationId: String, time: Date, trip: String? = nil, viaStationId: String? = nil) {
        self.originId = originId
        self.destinationId = destinationId
        self.time = time
        self.trip = trip
        self.viaStationId = viaStationId
    }
}

/// better-rail.co.il links (`web-links.ts`): opening a shared routes page in the app, and building one.
public enum WebLinks {
    public static let websiteOrigin = "https://better-rail.co.il"

    /// An https better-rail.co.il link (with or without www, on the default port), read as `new URL()` does.
    public static func isWebsiteURL(_ url: String) -> Bool {
        guard let parsed = JSCoercion.url(url), parsed.scheme?.lowercased() == "https",
            let host = parsed.host(percentEncoded: false)?.lowercased()
        else { return false }
        // WHATWG drops the default port, so only another one rules a link out
        if let port = parsed.port, port != 443 { return false }
        return host == "better-rail.co.il" || host == "www.better-rail.co.il"
    }

    /// A routes page link's journey; nil for other pages. A missing or invalid date or time is `now` (to the minute when
    /// the link has neither, as RN).
    public static func route(fromURL url: String, now: Date) -> WebsiteRoute? {
        guard isWebsiteURL(url), let parsed = JSCoercion.url(url) else { return nil }
        let path = parsed.path(percentEncoded: true)
        guard let match = path.wholeMatch(of: /(?:\/en)?\/routes\/([0-9]+)\/([0-9]+)\/?/) else { return nil }

        let params = JSCoercion.firstQueryValues(of: parsed)

        let today = IsraelTime.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        let date = params["date"] ?? String(format: "%04d-%02d-%02d", today.year ?? 0, today.month ?? 0, today.day ?? 0)
        let clock = params["time"] ?? String(format: "%02d:%02d", today.hour ?? 0, today.minute ?? 0)
        let time = wallClock("\(date) \(clock)") ?? now

        let trip = params["trip"].flatMap { $0.wholeMatch(of: /[0-9]+(?:-[0-9]+)*/) != nil ? $0 : nil }
        let via = params["viaStation"].flatMap { $0.wholeMatch(of: /[0-9]+/) != nil ? $0 : nil }
        return WebsiteRoute(
            originId: String(match.output.1), destinationId: String(match.output.2), time: time, trip: trip,
            viaStationId: via
        )
    }

    /// The website's home page in the app's language (`websiteHomeURL`): Hebrew at the root, every other language in English.
    public static func homeURL(language: AppLanguage) -> String {
        language == .hebrew ? "\(websiteOrigin)/" : "\(websiteOrigin)/en"
    }

    /// A routes page link (`websiteRouteURL`), its date and time on Israel's clock.
    public static func routeURL(
        originId: String, destinationId: String, time: Date, trainNumbers: [Int] = [], viaStationId: String? = nil,
        language: AppLanguage
    ) -> String {
        let prefix = language == .hebrew ? "" : "/en"
        let parts = IsraelTime.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: time)
        var params = [
            ("date", String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)),
            ("time", String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)),
        ]
        if !trainNumbers.isEmpty { params.append(("trip", trainNumbers.map(String.init).joined(separator: "-"))) }
        if let viaStationId, !viaStationId.isEmpty { params.append(("viaStation", viaStationId)) }
        let query = params.map { "\($0)=\(JSCoercion.formEncode($1))" }.joined(separator: "&")
        return "\(websiteOrigin)\(prefix)/routes/\(originId)/\(destinationId)?\(query)"
    }

    /// date-fns `parse(input, "yyyy-MM-dd HH:mm")` that must format back to the same text, on Israel's clock.
    private static func wallClock(_ input: String) -> Date? {
        guard let match = input.wholeMatch(of: /([0-9]{4})-([0-9]{2})-([0-9]{2}) ([0-9]{2}):([0-9]{2})/),
            let hour = Int(match.output.4), let minute = Int(match.output.5), hour < 24, minute < 60,
            IsraelTime.day(fromAPI: "\(match.output.1)-\(match.output.2)-\(match.output.3)") != nil
        else { return nil }
        let (_, year, month, day, _, _) = match.output
        let components = DateComponents(year: Int(year), month: Int(month), day: Int(day), hour: hour, minute: minute)
        guard let date = IsraelTime.calendar.date(from: components) else { return nil }
        // A time in the skipped DST hour normalizes to another one; RN reads it as invalid
        let back = IsraelTime.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let same =
            [back.year, back.month, back.day, back.hour, back.minute] == [
                components.year, components.month, components.day, hour, minute,
            ]
        return same ? date : nil
    }
}

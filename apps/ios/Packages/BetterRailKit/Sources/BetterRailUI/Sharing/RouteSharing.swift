import BetterRailKit
import Foundation

/// A calendar event for a route, ready for the event editor (`CalendarEventConfig` in `calendar-helpers.ts`).
public struct CalendarEventDraft: Sendable, Hashable {
    public var title: String
    public var startDate: Date
    public var endDate: Date
    public var location: String
    public var notes: String
    /// The journey's page on the website, the same link sharing sends
    public var url: URL?
}

/// A route's calendar event (`calendar-helpers.ts`). Station names follow the app language. Sharing is `RouteShareLink`.
public enum RouteSharing {
    /// `createEventConfig`: "Ride to <destination>" from departure to arrival, with each leg's train and boarding
    /// platform in the notes. nil for a route without trains (RN throws).
    public static func calendarEvent(
        for route: RouteItem, language: AppLanguage, stations: Stations, bundle: Bundle = Localized.bundle
    ) -> CalendarEventDraft? {
        guard let first = route.trains.first, let last = route.trains.last else { return nil }
        func name(_ id: Int) -> String { stations.name(of: id, in: language) ?? "" }

        let notes = route.trains.enumerated().flatMap { index, train -> [String] in
            var leg = [
                Localized.string(
                    "plan.trainFromToStation", train.trainNumber, name(train.originStationId),
                    name(train.destinationStationId), bundle: bundle
                )
            ]
            // Platform 0 means the platform wasn't set yet
            if train.originPlatform != 0 {
                leg.append("\(Localized.string("routeDetails.platform", bundle: bundle)) \(train.originPlatform)")
            }
            guard index > 0 else { return leg }
            return ["\(Localized.string("routeDetails.changeAt", bundle: bundle))\(name(train.originStationId))"] + leg
        }

        return CalendarEventDraft(
            title: Localized.string("plan.rideTo", name(last.destinationStationId), bundle: bundle),
            startDate: route.departureTime,
            endDate: route.arrivalTime,
            location: Localized.string("plan.trainStation", name(first.originStationId), bundle: bundle),
            notes: notes.joined(separator: "\n"),
            url: RouteShareLink.make(
                route: route, originId: String(first.originStationId), destinationId: String(last.destinationStationId),
                language: language, stations: stations)?.url
        )
    }
}

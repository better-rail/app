import BetterRailKit
import Foundation

/// A calendar event for a route, ready for the event editor (`CalendarEventConfig` in `calendar-helpers.ts`).
public struct CalendarEventDraft: Sendable, Hashable {
    public var title: String
    public var startDate: Date
    public var endDate: Date
    public var location: String
    public var notes: String
}

/// The text a route card shares or copies, and its calendar event (`route-share-helpers.ts`, `calendar-helpers.ts`).
/// Station names and the arrow's direction follow the app language; times are on Israel's clock.
public enum RouteSharing {
    /// The share sheet's subject
    public static func shareTitle(bundle: Bundle = Localized.bundle) -> String {
        Localized.string("routes.routeDetails", bundle: bundle)
    }

    /// `formatRouteForSharing`: the route's stations, date, departure and arrival.
    public static func shareText(
        for route: RouteItem, originId: String, destinationId: String, language: AppLanguage, use12Hour: Bool,
        stations: Stations, bundle: Bundle = Localized.bundle
    ) -> String {
        func name(_ id: String) -> String {
            let name = stations[id]?.name(in: language) ?? ""
            return name.isEmpty ? "Unknown Station" : name
        }
        let arrow = language == .hebrew || language == .arabic ? "←" : "→"
        let day = IsraelTime.calendar.dateComponents([.year, .month, .day], from: route.departureTime)
        let date = String(format: "%02d/%02d/%04d", day.day ?? 0, day.month ?? 0, day.year ?? 0)
        return [
            "🚆 \(name(originId)) \(arrow) \(name(destinationId))",
            "",
            "📅 \(date)",
            "\(Localized.string("routes.departsAt", bundle: bundle)) \(ClockFormat.time(route.departureTime, use12Hour: use12Hour))",
            "\(Localized.string("routes.arrivesAt", bundle: bundle)) \(ClockFormat.time(route.arrivalTime, use12Hour: use12Hour))",
        ].joined(separator: "\n")
    }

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
            notes: notes.joined(separator: "\n")
        )
    }
}

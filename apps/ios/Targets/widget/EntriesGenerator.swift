import BetterRailKit
import Foundation

/// The widget's timeline: one entry per departure today, then tomorrow's first train (or an empty entry).
struct EntriesGenerator {
    typealias Entry = TrainDetail

    var now: Date = .now

    func getTrains(
        originId: String, destinationId: String, label: String?, todayRoutes: [RouteItem], tomorrowRoutes: [RouteItem]
    ) -> [Entry] {
        let todayRoutes = cleanPastTrains(RouteList.withoutSlowerAlternatives(todayRoutes))
        let tomorrowRoutes = RouteList.withoutSlowerAlternatives(tomorrowRoutes)
        let daysDiff = getDaysDiff(tomorrowRoutes)
        let tomorrowRoutesForUpcomingTrains = daysDiff < 2 ? tomorrowRoutes : []

        if todayRoutes.isEmpty && tomorrowRoutes.isEmpty {
            return [getEmptyEntry(originId: originId, destinationId: destinationId, label: label)]
        }

        var entries: [Entry] = []
        if !todayRoutes.isEmpty {
            entries = generateEntriesForRoutes(
                todayRoutes, tomorrowRoutesForUpcomingTrains, originId: originId, destinationId: destinationId,
                label: label)
        }

        let lastTrainEntryDate = todayRoutes.last.map { $0.departureTime.addingTimeInterval(60) } ?? now

        if !tomorrowRoutes.isEmpty && daysDiff < 2 {
            var tomorrowEntries = generateEntriesForRoutes(
                tomorrowRoutes, [], originId: originId, destinationId: destinationId, label: label)
            // Tomorrow's first train shows once today's last one has left
            tomorrowEntries[0].date = lastTrainEntryDate
            entries.append(tomorrowEntries[0])
        } else {
            // No trains tomorrow (or tomorrow isn't the next service day): the empty entry after today's last train
            entries.append(
                getEmptyEntry(originId: originId, destinationId: destinationId, label: label, date: lastTrainEntryDate))
        }

        return entries
    }

    func generateEntriesForRoutes(
        _ routes: [RouteItem], _ tomorrowRoutes: [RouteItem], originId: String, destinationId: String, label: String?
    ) -> [Entry] {
        let origin = WidgetEnvironment.station(originId)
        let destination = WidgetEnvironment.station(destinationId)
        let upcomingRoutes = routes + tomorrowRoutes

        return routes.enumerated().compactMap { index, route in
            guard let first = route.trains.first, let last = route.trains.last else { return nil }
            // The first entry shows right away, each later one a minute after the previous train left
            let date = index == 0 ? now : routes[index - 1].departureTime.addingTimeInterval(60)

            var entry = Entry(
                date: date,
                departureDate: first.departureTime,
                departureTime: WidgetEnvironment.time(first.departureTime),
                arrivalTime: WidgetEnvironment.time(last.arrivalTime),
                platform: first.originPlatform,
                trainNumber: first.trainNumber,
                origin: origin,
                destination: destination,
                label: label,
                upcomingTrains: nil
            )

            if upcomingRoutes.count > index + 1 {
                // Enough for the extra large widget; smaller families take a prefix
                let next = Array(upcomingRoutes[(index + 1)...].prefix(9))
                entry.upcomingTrains = getUpcomingTrains(entry.isTomorrow, routes: next)
            }
            return entry
        }
    }

    func getEmptyEntry(
        originId: String, destinationId: String, label: String?, status: Entry.Status = .noTrains, date: Date? = nil
    ) -> Entry {
        Entry(
            date: date ?? now,
            status: status,
            departureDate: .distantPast,
            departureTime: "",
            arrivalTime: "",
            platform: 0,
            trainNumber: 0,
            origin: WidgetEnvironment.station(originId),
            destination: WidgetEnvironment.station(destinationId),
            label: label,
            upcomingTrains: []
        )
    }

    /// A placed widget whose configuration has no usable stations
    func unconfiguredEntry() -> Entry {
        let none = WidgetStation(id: "", name: "")
        return Entry(
            date: now, status: .unconfigured, departureDate: .distantPast, departureTime: "", arrivalTime: "",
            platform: 0, trainNumber: 0, origin: none, destination: none, label: nil, upcomingTrains: [])
    }

    /// An entry's upcoming schedule
    func getUpcomingTrains(_ isTomorrow: Bool, routes: [RouteItem]) -> [UpcomingTrain] {
        routes.compactMap { route in
            guard let first = route.trains.first, let last = route.trains.last,
                isTomorrow || shouldShowUpcomingTrain(isRouteTomorrow(route), route.departureTime, now: now)
            else { return nil }
            return UpcomingTrain(
                departureTime: WidgetEnvironment.time(first.departureTime),
                arrivalTime: WidgetEnvironment.time(last.arrivalTime),
                durationMinutes: Int(last.arrivalTime.timeIntervalSince(first.departureTime) / 60),
                platform: first.originPlatform,
                trainNumber: first.trainNumber
            )
        }
    }

    func cleanPastTrains(_ routes: [RouteItem]) -> [RouteItem] {
        routes.filter { now < $0.departureTime }
    }

    /// Days from the start of today to the first of tomorrow's routes
    func getDaysDiff(_ tomorrowRoutes: [RouteItem]) -> Int {
        guard let first = tomorrowRoutes.first else { return 0 }
        let calendar = IsraelTime.calendar
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: first.departureTime).day ?? 0
    }

    private func isRouteTomorrow(_ route: RouteItem) -> Bool {
        let calendar = IsraelTime.calendar
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) else { return false }
        return calendar.isDate(route.departureTime, inSameDayAs: tomorrow)
    }
}

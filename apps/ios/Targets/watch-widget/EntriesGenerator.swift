import BetterRailKit
import Foundation

struct EntriesGenerator {
  typealias Entry = TrainDetail

  let origin: Station
  let destination: Station
  let label: String?

  func getTrains(todayRoutes: [RouteItem], tomorrowRoutes: [RouteItem]) -> [Entry] {
    var entries: [Entry] = []

    let todayRoutes = cleanPastTrains(RouteList.withoutSlowerAlternatives(todayRoutes))
    let tomorrowRoutes = RouteList.withoutSlowerAlternatives(tomorrowRoutes)
    let tomorrowRoutesForUpcomingTrains = getDaysDiff(tomorrowRoutes) < 2 ? tomorrowRoutes : []

    if todayRoutes.isEmpty && tomorrowRoutes.isEmpty {
      entries.append(getEmptyEntry())
    } else {
      if !todayRoutes.isEmpty {
        entries = generateEntriesForRoutes(todayRoutes, tomorrowRoutesForUpcomingTrains)
      }

      let lastTrainEntryDate = todayRoutes.last.map { $0.trains[0].departureTime.addingTimeInterval(60) } ?? .now

      if !tomorrowRoutes.isEmpty {
        if getDaysDiff(tomorrowRoutes) < 2 {
          var tomorrowEntries = generateEntriesForRoutes(tomorrowRoutes, [])
          tomorrowEntries[0].date = lastTrainEntryDate

          // Add tomorrow's first entry as the last entry for today
          entries.append(tomorrowEntries[0])
        } else {
          // If the first entry is two days in the future, display no trains are available
          entries = [getEmptyEntry(date: lastTrainEntryDate)]
        }
      } else {
        // If there are no trains coming up tomorrow, display an empty entry at the end of today's entries
        entries.append(getEmptyEntry(date: lastTrainEntryDate))
      }
    }

    return entries
  }

  func generateEntriesForRoutes(_ routes: [RouteItem], _ tomorrowRoutes: [RouteItem]) -> [Entry] {
    var entries: [Entry] = []

    for index in routes.indices {
      let trains = routes[index].trains
      let firstRouteTrain = trains[0]
      let lastRouteTrain = trains[trains.count - 1]

      // The first entry shows up right away, later ones a minute after the previous train leaves
      let date = index == 0 ? Date() : routes[index - 1].trains[0].departureTime.addingTimeInterval(60)

      var entry = Entry(
        date: date,
        departureDate: firstRouteTrain.departureTime,
        departureTime: WatchLocale.time(firstRouteTrain.departureTime),
        arrivalTime: WatchLocale.time(lastRouteTrain.arrivalTime),
        platform: firstRouteTrain.originPlatform,
        trainNumber: firstRouteTrain.trainNumber,
        origin: origin,
        destination: destination,
        label: label,
        upcomingTrains: nil
      )

      let upcomingRoutes = routes + tomorrowRoutes
      if upcomingRoutes.count > 1 {
        // Up to 5 of the routes after this one
        let nextRoutes = Array(upcomingRoutes[(index + 1)...].prefix(5))
        entry.upcomingTrains = getUpcomingTrains(entry.isTomorrow, routes: nextRoutes)
      }

      entries.append(entry)
    }

    return entries
  }

  func getEmptyEntry(status: TrainDetail.Status = .noTrains, date: Date = Date()) -> TrainDetail {
    let code = status == .failed ? 404 : 300
    return TrainDetail(
      date: date,
      status: status,
      departureDate: nil,
      departureTime: "\(code)",
      arrivalTime: "\(code)",
      platform: code,
      trainNumber: code,
      origin: origin,
      destination: destination,
      label: label,
      upcomingTrains: []
    )
  }

  /// Generate an upcoming schedule for an entry
  func getUpcomingTrains(_ isTomorrow: Bool, routes: [RouteItem]) -> [UpcomingTrain] {
    routes
      .filter { isTomorrow || shouldShowUpcomingTrain($0.isTomorrow, $0.departureTime) }
      .map { route in
        let firstRouteTrain = route.trains[0]
        let lastRouteTrain = route.trains[route.trains.count - 1]
        return UpcomingTrain(
          departureTime: WatchLocale.time(firstRouteTrain.departureTime),
          arrivalTime: WatchLocale.time(lastRouteTrain.arrivalTime),
          platform: firstRouteTrain.originPlatform,
          trainNumber: firstRouteTrain.trainNumber
        )
      }
  }

  func cleanPastTrains(_ routes: [RouteItem]) -> [RouteItem] {
    let now = Date()
    return routes.filter { now < $0.trains[0].departureTime }
  }

  func getDaysDiff(_ tomorrowRoutes: [RouteItem]) -> Int {
    guard let first = tomorrowRoutes.first else { return 0 }
    let calendar = IsraelTime.calendar
    return calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: first.departureTime).day ?? 0
  }
}

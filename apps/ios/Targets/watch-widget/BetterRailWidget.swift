import BetterRailKit
import Foundation
import SwiftUI
import WidgetKit

struct Provider: AppIntentTimelineProvider {
  typealias Entry = TrainDetail

  func placeholder(in context: Context) -> Entry { createSnapshotEntry() }

  func snapshot(for configuration: RouteConfigurationIntent, in context: Context) async -> Entry {
    guard let (origin, destination) = stations(of: configuration), context.isPreview || !configuration.lostItsStation
    else {
      // Sample trains for the gallery only; a complication without its stations asks to be edited
      return context.isPreview ? createSnapshotEntry() : TrainDetail.unconfigured()
    }
    return createSnapshotEntry(origin: origin, destination: destination, label: configuration.label)
  }

  /// The favorites the watch app stored, offered when the rider adds a complication or Smart Stack widget
  func recommendations() -> [AppIntentRecommendation<RouteConfigurationIntent>] {
    WatchFavoritesStorage.load().map { route in
      let intent = RouteConfigurationIntent(
        origin: RouteStationEntity(route.origin), destination: RouteStationEntity(route.destination), label: route.label)
      return AppIntentRecommendation(intent: intent, description: route.label ?? (route.originName + " → " + route.destinationName))
    }
  }

  func timeline(for configuration: RouteConfigurationIntent, in context: Context) async -> Timeline<Entry> {
    if configuration.lostItsStation {
      // Not the default route's trains: the rider would take them for theirs.
      RouteWidgetReload.now()
      return Timeline(entries: [TrainDetail.unconfigured()], policy: .after(Date().addingTimeInterval(5 * 60)))
    }
    guard let (origin, destination) = stations(of: configuration) else {
      // A station missing from the catalog: check again later
      let retryTime = Date().addingTimeInterval(30 * 60)
      return Timeline(entries: [TrainDetail.unconfigured()], policy: .after(retryTime))
    }
    let generator = EntriesGenerator(origin: origin, destination: destination, label: configuration.label)

    let now = Date()
    // Calendar days in Israel: adding 24 hours picks the wrong service day across a DST change
    let tomorrow = IsraelTime.sameTimeNextDay(now)
    async let todayRoutes = fetchRoutes(originId: origin.id, destinationId: destination.id, date: now)
    async let tomorrowRoutes = fetchRoutes(originId: origin.id, destinationId: destination.id, date: tomorrow)
    let routes = (today: await todayRoutes, tomorrow: await tomorrowRoutes)

    guard let today = routes.today else {
      // Something went wrong, try again in 30 minutes
      let retryTime = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date()
      return Timeline(entries: [generator.getEmptyEntry(status: .failed)], policy: .after(retryTime))
    }

    let entries = generator.getTrains(todayRoutes: today, tomorrowRoutes: routes.tomorrow ?? [])
    // Refresh the widget at Israel's next midnight
    return Timeline(entries: entries, policy: .after(IsraelTime.startOfNextDay(now)))
  }

  /// Nil when a station is missing, or isn't in the catalog
  private func stations(of configuration: RouteConfigurationIntent) -> (origin: Station, destination: Station)? {
    guard let originId = configuration.origin?.id, let origin = WatchLocale.stations[originId],
          let destinationId = configuration.destination?.id, let destination = WatchLocale.stations[destinationId]
    else { return nil }
    return (origin, destination)
  }

  private func fetchRoutes(originId: String, destinationId: String, date: Date) async -> [RouteItem]? {
    let api = RouteAPI(client: APIClient(), stations: WatchLocale.stations)
    let (day, hour) = RouteSearch.apiDateAndHour(date)
    return try? await api.getRoutes(originId: originId, destinationId: destinationId, date: day, hour: hour)
  }
}

struct BetterRailWidget: Widget {
  let kind: String = "BetterRailWidget"

  var body: some WidgetConfiguration {
    AppIntentConfiguration(kind: kind, intent: RouteConfigurationIntent.self, provider: Provider()) { entry in
      BetterRailWidgetView(entry: entry)
    }
    .configurationDisplayName("Schedule")
    .description("Display the upcoming train times.")
    .contentMarginsDisabled()
    .supportedFamilies([.accessoryCircular, .accessoryInline, .accessoryRectangular, .accessoryCorner])
  }
}

#Preview(as: .accessoryRectangular) {
  BetterRailWidget()
} timeline: {
  createSnapshotEntry()
}

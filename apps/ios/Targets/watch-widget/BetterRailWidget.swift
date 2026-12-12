import BetterRailKit
import Foundation
import SwiftUI
import WidgetKit

struct Provider: IntentTimelineProvider {
  typealias Entry = TrainDetail

  func placeholder(in context: Context) -> Entry { createSnapshotEntry() }

  func getSnapshot(for configuration: RouteIntent, in context: Context, completion: @escaping (TrainDetail) -> Void) {
    let stations = WatchLocale.stations
    if let originId = configuration.origin?.identifier, let origin = stations[originId],
       let destinationId = configuration.destination?.identifier, let destination = stations[destinationId] {
      completion(createSnapshotEntry(origin: origin, destination: destination, label: configuration.label))
    } else {
      // Sample trains for the gallery only; a complication without known stations asks to be edited
      completion(context.isPreview ? createSnapshotEntry() : TrainDetail.unconfigured())
    }
  }

  /// The favorites the watch app stored, offered when the rider adds a complication or Smart Stack widget
  func recommendations() -> [IntentRecommendation<RouteIntent>] {
    WatchFavoritesStorage.load().map { route in
      let intent = RouteIntent()
      intent.label = route.label
      intent.origin = INStation(identifier: route.origin.id, display: route.originName)
      intent.destination = INStation(identifier: route.destination.id, display: route.destinationName)
      return IntentRecommendation(intent: intent, description: route.label ?? (route.originName + " → " + route.destinationName))
    }
  }

  func getTimeline(for configuration: RouteIntent, in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
    let stations = WatchLocale.stations
    guard let originId = configuration.origin?.identifier, let origin = stations[originId],
          let destinationId = configuration.destination?.identifier, let destination = stations[destinationId]
    else {
      // A station missing from the catalog: WidgetKit waits for a completion, so check again later
      let retryTime = Date().addingTimeInterval(30 * 60)
      return completion(Timeline(entries: [TrainDetail.unconfigured()], policy: .after(retryTime)))
    }
    let generator = EntriesGenerator(origin: origin, destination: destination, label: configuration.label)
    // WidgetKit calls the handler once, from any thread
    nonisolated(unsafe) let completion = completion

    Task {
      let now = Date()
      // Calendar days in Israel: adding 24 hours picks the wrong service day across a DST change
      let tomorrow = IsraelTime.sameTimeNextDay(now)
      async let todayRoutes = fetchRoutes(originId: originId, destinationId: destinationId, date: now)
      async let tomorrowRoutes = fetchRoutes(originId: originId, destinationId: destinationId, date: tomorrow)
      let routes = (today: await todayRoutes, tomorrow: await tomorrowRoutes)

      guard let today = routes.today else {
        // Something went wrong, try again in 30 minutes
        let retryTime = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date()
        completion(Timeline(entries: [generator.getEmptyEntry(status: .failed)], policy: .after(retryTime)))
        return
      }

      let entries = generator.getTrains(todayRoutes: today, tomorrowRoutes: routes.tomorrow ?? [])
      // Refresh the widget at Israel's next midnight
      completion(Timeline(entries: entries, policy: .after(IsraelTime.startOfNextDay(now))))
    }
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
    IntentConfiguration(kind: kind, intent: RouteIntent.self, provider: Provider()) { entry in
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

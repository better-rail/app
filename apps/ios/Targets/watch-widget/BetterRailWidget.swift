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
      completion(createSnapshotEntry())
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
    else { return }
    let generator = EntriesGenerator(origin: origin, destination: destination, label: configuration.label)
    // WidgetKit calls the handler once, from any thread
    nonisolated(unsafe) let completion = completion

    Task {
      let now = Date()
      let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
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
      // Refresh the widget after midnight
      let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
      completion(Timeline(entries: entries, policy: .after(nextDay.midnight)))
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

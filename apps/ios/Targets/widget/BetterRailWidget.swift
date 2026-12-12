import BetterRailKit
import Foundation
import SwiftUI
import WidgetKit

struct Provider: IntentTimelineProvider {
    typealias Entry = TrainDetail

    func placeholder(in context: Context) -> Entry { sized(createSnapshotEntry(), width: context.displaySize.width) }

    func getSnapshot(
        for configuration: RouteIntent, in context: Context, completion: @escaping @Sendable (Entry) -> Void
    ) {
        let width = context.displaySize.width
        guard let route = WidgetRoute(configuration) else {
            return completion(sized(createSnapshotEntry(), width: width))
        }
        let entry = createSnapshotEntry(
            origin: WidgetEnvironment.station(route.originId),
            destination: WidgetEnvironment.station(route.destinationId), label: route.label)
        completion(sized(entry, width: width))
    }

    func getTimeline(
        for configuration: RouteIntent, in context: Context, completion: @escaping @Sendable (Timeline<Entry>) -> Void
    ) {
        // Read the intent here: it isn't Sendable
        let route = WidgetRoute(configuration)
        let width = context.displaySize.width
        Task {
            let timeline = await Self.timeline(for: route)
            completion(Timeline(entries: timeline.entries.map { sized($0, width: width) }, policy: timeline.policy))
        }
    }

    private func sized(_ entry: Entry, width: CGFloat) -> Entry {
        var entry = entry
        entry.displayWidth = width
        return entry
    }

    private static func timeline(for route: WidgetRoute?) async -> Timeline<Entry> {
        // A placed widget always has both stations (StationIntent provides defaults)
        guard let route else { return Timeline(entries: [createSnapshotEntry()], policy: .never) }

        let now = Date.now
        let generator = EntriesGenerator(now: now)
        let api = RouteAPI(client: APIClient(), stations: WidgetEnvironment.stations)
        let tomorrow = now.addingTimeInterval(24 * 60 * 60)
        async let todayRoutes = Self.routes(api: api, route: route, time: now)
        async let tomorrowRoutes = Self.routes(api: api, route: route, time: tomorrow)

        guard let today = await todayRoutes else {
            // Try again in 30 minutes
            let entry = generator.getEmptyEntry(
                originId: route.originId, destinationId: route.destinationId, label: route.label, status: .failed)
            return Timeline(entries: [entry], policy: .after(now.addingTimeInterval(30 * 60)))
        }
        let entries = generator.getTrains(
            originId: route.originId, destinationId: route.destinationId, label: route.label, todayRoutes: today,
            tomorrowRoutes: await tomorrowRoutes ?? [])
        // Refresh after tomorrow's midnight
        let midnight = Calendar.current.startOfDay(for: tomorrow)
        return Timeline(entries: entries, policy: .after(midnight))
    }

    /// Nil when the request failed
    private static func routes(api: RouteAPI, route: WidgetRoute, time: Date) async -> [RouteItem]? {
        let (date, hour) = RouteSearch.apiDateAndHour(time)
        return try? await api.getRoutes(
            originId: route.originId, destinationId: route.destinationId, date: date, hour: hour)
    }
}

/// The stations a placed widget is configured with (its archived `RouteIntent`)
struct WidgetRoute: Sendable, Equatable {
    let originId: String
    let destinationId: String
    let label: String?

    init?(_ configuration: RouteIntent) {
        self.init(
            originId: configuration.origin?.identifier, destinationId: configuration.destination?.identifier,
            label: configuration.label)
    }

    init?(originId: String?, destinationId: String?, label: String?) {
        guard let originId, let destinationId, !originId.isEmpty, !destinationId.isEmpty else { return nil }
        self.originId = originId
        self.destinationId = destinationId
        self.label = label
    }
}

struct BetterRailWidget: Widget {
    let kind: String = "BetterRailWidget"

    var supportedFamilies: [WidgetFamily] {
        var families: [WidgetFamily] = [
            .systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryInline, .accessoryRectangular,
        ]
        if #available(iOS 27.0, *) {
            families.append(.systemExtraLargePortrait)
        }
        return families
    }

    var body: some WidgetConfiguration {
        IntentConfiguration(kind: kind, intent: RouteIntent.self, provider: Provider()) { entry in
            BetterRailWidgetView(entry: entry)
        }
        .configurationDisplayName("Schedule")
        .description("Display the upcoming train times.")
        .contentMarginsDisabled()
        .supportedFamilies(supportedFamilies)
    }
}

#Preview(as: .systemSmall) {
    BetterRailWidget()
} timeline: {
    createSnapshotEntry()
}

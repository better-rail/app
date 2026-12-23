import BetterRailKit
import Foundation
import SwiftUI
import WidgetKit

struct Provider: AppIntentTimelineProvider {
    typealias Entry = TrainDetail

    func placeholder(in context: Context) -> Entry { sized(createSnapshotEntry(), width: context.displaySize.width) }

    func snapshot(for configuration: RouteConfigurationIntent, in context: Context) async -> Entry {
        let width = context.displaySize.width
        guard let route = WidgetRoute(configuration), context.isPreview || !configuration.lostItsStation else {
            // Sample trains for the gallery only; a placed widget without its stations asks to be edited
            let entry = context.isPreview ? createSnapshotEntry() : EntriesGenerator().unconfiguredEntry()
            return sized(entry, width: width)
        }
        let entry = createSnapshotEntry(
            origin: WidgetEnvironment.station(route.originId),
            destination: WidgetEnvironment.station(route.destinationId), label: route.label)
        return sized(entry, width: width)
    }

    func timeline(for configuration: RouteConfigurationIntent, in context: Context) async -> Timeline<Entry> {
        let width = context.displaySize.width
        let timeline =
            configuration.lostItsStation
            ? Self.lostStationTimeline() : await Self.timeline(for: WidgetRoute(configuration))
        return Timeline(entries: timeline.entries.map { sized($0, width: width) }, policy: timeline.policy)
    }

    private func sized(_ entry: Entry, width: CGFloat) -> Entry {
        var entry = entry
        entry.displayWidth = width
        return entry
    }

    /// Not the default route's trains: the rider would take them for theirs
    private static func lostStationTimeline() -> Timeline<Entry> {
        RouteWidgetReload.now()
        let retry = TimelineReloadPolicy.after(.now.addingTimeInterval(5 * 60))
        return Timeline(entries: [EntriesGenerator().unconfiguredEntry()], policy: retry)
    }

    private static func timeline(for route: WidgetRoute?) async -> Timeline<Entry> {
        let now = Date.now
        let generator = EntriesGenerator(now: now)
        let retry = TimelineReloadPolicy.after(now.addingTimeInterval(30 * 60))
        // A new widget starts with both stations, but one can be missing, or no longer in the catalog
        guard let route else { return Timeline(entries: [generator.unconfiguredEntry()], policy: retry) }

        let api = RouteAPI(client: APIClient(), stations: WidgetEnvironment.stations)
        // Calendar days in Israel: adding 24 hours picks the wrong service day across a DST change
        let tomorrow = IsraelTime.sameTimeNextDay(now)
        async let todayRoutes = Self.routes(api: api, route: route, time: now)
        async let tomorrowRoutes = Self.routes(api: api, route: route, time: tomorrow)

        guard let today = await todayRoutes else {
            // Try again in 30 minutes
            let entry = generator.getEmptyEntry(
                originId: route.originId, destinationId: route.destinationId, label: route.label, status: .failed)
            return Timeline(entries: [entry], policy: retry)
        }
        let entries = generator.getTrains(
            originId: route.originId, destinationId: route.destinationId, label: route.label, todayRoutes: today,
            tomorrowRoutes: await tomorrowRoutes ?? [])
        // Refresh at Israel's next midnight
        return Timeline(entries: entries, policy: .after(IsraelTime.startOfNextDay(now)))
    }

    /// Nil when the request failed
    private static func routes(api: RouteAPI, route: WidgetRoute, time: Date) async -> [RouteItem]? {
        let (date, hour) = RouteSearch.apiDateAndHour(time)
        return try? await api.getRoutes(
            originId: route.originId, destinationId: route.destinationId, date: date, hour: hour)
    }
}

/// The stations a placed widget is configured with (its `RouteConfigurationIntent`)
struct WidgetRoute: Sendable, Equatable {
    let originId: String
    let destinationId: String
    let label: String?

    init?(_ configuration: RouteConfigurationIntent) {
        self.init(
            originId: configuration.origin?.id, destinationId: configuration.destination?.id,
            label: configuration.label)
    }

    /// Nil when a station is missing, or isn't in the catalog (e.g. a station that was removed)
    init?(originId: String?, destinationId: String?, label: String?, stations: Stations = WidgetEnvironment.stations) {
        guard let originId, let destinationId, stations[originId] != nil, stations[destinationId] != nil else {
            return nil
        }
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
        AppIntentConfiguration(kind: kind, intent: RouteConfigurationIntent.self, provider: Provider()) { entry in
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

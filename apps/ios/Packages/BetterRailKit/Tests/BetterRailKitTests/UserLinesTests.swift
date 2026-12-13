import Foundation
import Testing

@testable import BetterRailKit

/// `user-lines.test.ts` and `station-alerts-lines.test.ts`
struct UserLinesTests {
    let lines = RailLines.bundled
    var line1: RailLine { lines["1"]! }

    func disruption(_ id: String, _ level: ServiceStatusLevel, _ stationIds: [String]?) -> Disruption {
        Disruption(
            id: id, kind: stationIds != nil ? .suspension : .delays, level: level,
            section: stationIds.map {
                DisruptionSection(fromStationId: $0.first!, toStationId: $0.last!, stationIds: $0)
            })
    }

    func lineStatus(_ lineId: String, _ disruptions: [Disruption]) -> LineStatus {
        LineStatus(
            lineId: lineId, level: disruptions.first?.level ?? .goodService, disruptions: disruptions,
            trains: LineTrainCounts(active: 10, delayed: 0, cancelled: 0, maxDelayMinutes: 0),
            line: LineCatalogueEcho(badge: lineId, color: "#000000", name: .init(he: "", en: ""), stationIds: []))
    }

    func route(_ originId: String, _ destinationId: String) -> UserRoute {
        UserRoute(originId: originId, destinationId: destinationId)
    }

    @Test func plannedRouteFirstThenFavouritesEachPairOnce() {
        let routes = RailLines.userRoutes(
            plannedOriginId: "2100", plannedDestinationId: "3700",
            favorites: [("3700", "2100"), ("1600", "2800")])
        #expect(routes == [route("2100", "3700"), route("1600", "2800")])
    }

    @Test func aHalfPlannedRouteAndARouteToTheSameStationAreNoRoutes() {
        #expect(
            RailLines.userRoutes(plannedOriginId: "2100", plannedDestinationId: nil, favorites: [("3700", "3700")])
                .isEmpty)
    }

    @Test func linesServingCallAtBothEnds() {
        #expect(lines.linesServing(route("1600", "2100")).map(\.id) == ["1", "3"])
        #expect(lines.linesServing(route("3600", "3700")).map(\.id).contains("1"))
        #expect(lines.linesServing(route("3600", "3700")).count > 2)
        // Nahariya and Dimona: a change is needed between them
        #expect(lines.linesServing(route("1600", "7500")).isEmpty)
    }

    @Test func userLineIdsInRouteOrderEachOnce() {
        let ids = lines.userLineIds([route("1600", "2100"), route("3600", "3700")])
        #expect(ids.first == "1")
        #expect(Set(ids).count == ids.count)
    }

    @Test func routeStretchIsInclusiveWhicheverWayRound() {
        let stretch = ["2100", "2200", "2300", "2500", "2800"]
        #expect(RailLines.routeStretch(line1, route("2100", "2800")) == stretch)
        #expect(RailLines.routeStretch(line1, route("2800", "2100")) == stretch)
        #expect(RailLines.routeStretch(line1, route("2100", "7300")).isEmpty)
    }

    @Test func concernsRoute() {
        let r = route("2100", "2800")
        #expect(RailLines.concernsRoute(line1, disruption("a", .partSuspended, ["2300", "2500", "2800", "2820"]), r))
        #expect(!RailLines.concernsRoute(line1, disruption("b", .partSuspended, ["3600", "3700", "4600"]), r))
        #expect(RailLines.concernsRoute(line1, disruption("c", .severeDelays, nil), r))
        #expect(!RailLines.concernsRoute(line1, disruption("d", .minorDelays, nil), r))
        #expect(!RailLines.concernsRoute(line1, disruption("e", .goodService, ["2300", "2500"]), r))
    }

    @Test func userDisruptionsWorstFirstEachOnce() {
        let minor = disruption("minor", .minorDelays, ["2100", "2200"])
        let suspended = disruption("suspended", .suspended, ["2500", "2800"])
        let elsewhere = disruption("elsewhere", .severeDelays, ["300", "400"])
        let statuses = [
            lineStatus("1", [minor, suspended, elsewhere]), lineStatus("2", [disruption("x", .suspended, nil)]),
        ]
        let found = lines.userDisruptions(lines: statuses, routes: [route("2100", "2800"), route("2200", "2500")])
        #expect(found.map(\.disruption.id) == ["suspended", "minor"])
        #expect(found.first?.status.lineId == "1")
        #expect(lines.userDisruptions(nil, routes: [route("2100", "2800")]).isEmpty)
    }

    @Test func trafficLight() {
        #expect(TrafficLight(.goodService) == .goodService)
        #expect(TrafficLight(.minorDelays) == .minorDelays)
        #expect(TrafficLight(.severeDelays) == .severeDelays)
        #expect(TrafficLight(.partSuspended) == .severeDelays)
        #expect(TrafficLight(.suspended) == .severeDelays)
        #expect(TrafficLight(.noService) == nil)
        #expect(TrafficLight(.unknown) == nil)
        #expect(TrafficLight(nil) == nil)
    }

    @Test func alertLinesAreEveryLineCallingOnAnyTimetable() {
        let ids = lines.alertLines(for: "3700").map(\.id)
        #expect(ids.contains("1"))
        #expect(ids.contains("2"))
        #expect(lines.alertLines(for: "1234").isEmpty)
    }

    @Test func tappingALineNarrowsGrowsAndFallsBackToEveryLine() {
        let all = ["1", "2", "7"]
        #expect(RailLines.toggleChoice(nil, "2", all: all) == ["2"])
        #expect(RailLines.toggleChoice(["2"], "7", all: all) == ["2", "7"])
        #expect(RailLines.toggleChoice(["2", "7"], "1", all: all) == nil)
        #expect(RailLines.toggleChoice(["2"], "2", all: all) == nil)
        #expect(RailLines.toggleChoice(["7", "2"], "2", all: all) == ["7"])
    }

    @Test func theBundledCatalogueReads() {
        #expect(lines.lines.count == 14)
        #expect(lines["3X"]?.badge == "34")
        #expect(lines["3X"]?.badgeStyle == .outline)
        #expect(lines.pattern(.night).lines == ["1", "7"])
    }

    @Test func lineStopsLeaveOutRunThroughStationsAndMarkTheWorstDisruption() {
        let status = lineStatus(
            "1",
            [
                disruption("a", .minorDelays, ["2100", "2200"]), disruption("b", .suspended, ["2200", "2300"]),
                disruption("extra", .goodService, ["2500"]),
            ])
        let stops = lines.lineStops(line1, status: status, dayType: .weekday)
        // Line 1 runs through Herzliya (3500) on weekdays without calling; Binyamina (2500) is irregular
        #expect(!stops.map(\.stationId).contains("3500"))
        #expect(stops.first { $0.stationId == "2500" }?.irregular == true)
        #expect(stops.first { $0.stationId == "2500" }?.level == nil)
        #expect(stops.first { $0.stationId == "2100" }?.level == .minorDelays)
        #expect(stops.first { $0.stationId == "2200" }?.level == .suspended)
        #expect(lines.lineStops(line1, status: nil, dayType: .weekend).map(\.stationId).contains("3500"))
    }
}

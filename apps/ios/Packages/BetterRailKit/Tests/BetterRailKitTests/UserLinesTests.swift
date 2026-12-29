import Foundation
import Testing

@testable import BetterRailKit

/// `user-lines.test.ts`. Nahariya – Modi'in: Nahariya (1600), Akko, …, Haifa Center (2100), Bat Galim, Hof HaCarmel,
/// Atlit, Binyamina (2800), … Nahariya – Be'er Sheva (line 3) runs the same coast; Binyamina – Ashkelon (line 2)
/// starts at Binyamina.
struct UserLinesTests {
    private typealias Fix = StatusFixture

    private func route(_ originId: String, _ destinationId: String) -> UserRoute {
        UserRoute(originId: originId, destinationId: destinationId)
    }

    private func lineStatus(_ lineId: String, _ disruptions: [Disruption]) -> LineStatus {
        Fix.lineStatus(lineId, disruptions.first?.level ?? .goodService, disruptions)
    }

    private func disruption(_ id: String, _ level: ServiceStatusLevel, _ stationIds: [String]?) -> Disruption {
        Fix.disruption(id, level, stationIds, kind: stationIds == nil ? .delays : .suspension)
    }

    @Test func thePlannedRouteComesFirstThenTheFavouritesEachPairOnceWhicheverWayRound() {
        let routes = UserLines.routes(
            plan: RoutePlan(originId: "2100", destinationId: "3700"),
            favorites: [
                FavoriteRoute(originId: "3700", destinationId: "2100"),
                FavoriteRoute(originId: "1600", destinationId: "2800"),
            ])
        #expect(routes == [route("2100", "3700"), route("1600", "2800")])
    }

    @Test func aHalfPlannedRouteAndARouteToTheSameStationAreNoRoutes() {
        let routes = UserLines.routes(
            plan: RoutePlan(originId: "2100"), favorites: [FavoriteRoute(originId: "3700", destinationId: "3700")])
        #expect(routes.isEmpty)
    }

    @Test func theLinesCallingAtBothEnds() {
        #expect(UserLines.linesServing(route("1600", "2100")).map(\.id) == ["1", "3"])
        #expect(UserLines.linesServing(route("3600", "3700")).map(\.id).contains("1"))
        #expect(UserLines.linesServing(route("3600", "3700")).count > 2)
    }

    @Test func aLineCallingAtAnEndOnlyAtNightServesTheRouteOnlyAtNight() {
        // Hadera West to Tel Aviv: the Nahariya – Modi'in trains run through Hadera West by day
        let rider = route("3100", "3700")
        #expect(UserLines.lineIds(for: [rider]).contains("1"))
        #expect(UserLines.lineIds(for: [rider], on: .night).contains("1"))
        for dayType in [DayType.weekday, .weekend] {
            let ids = UserLines.lineIds(for: [rider], on: dayType)
            #expect(!ids.contains("1"))
            #expect(ids.contains("2"))
        }
        let snapshot = Fix.snapshot([lineStatus("1", [disruption("cut", .suspended, ["3100", "3300"])])])
        #expect(UserLines.alertLevel(in: snapshot, routes: [rider], on: .night) == .severeDelays)
        #expect(UserLines.alertLevel(in: snapshot, routes: [rider], on: .weekday) == nil)
    }

    @Test func theLinesThatCallAtAStationOnlyAtNight() {
        #expect(RailLines.callingOnlyAtNight(at: "3100") == ["1"])
        // At Tel Aviv it calls by day too
        #expect(RailLines.callingOnlyAtNight(at: "3700").isEmpty)
    }

    @Test func aLineWithNoTrainsAroundNowIsNotListed() {
        let snapshot = Fix.snapshot([
            Fix.lineStatus("1", .goodService), Fix.lineStatus("2", .noService), Fix.lineStatus("3", .unknown),
            Fix.lineStatus("7", .suspended),
        ])
        #expect(snapshot.runningLines.map(\.lineId) == ["1", "3", "7"])
        let station = StationStatus(
            snapshot: snapshot, stationId: "3100", dayType: .weekday, departures: .unavailable, now: Fix.now)
        #expect(station.lines.map(\.id) == ["2", "7"])
        #expect(station.runningLines.map(\.id) == ["7"])
    }

    @Test func noLineServesARouteBetweenStationsNoLineShares() {
        // Nahariya and Dimona: a change is needed between them
        #expect(UserLines.linesServing(route("1600", "7500")).isEmpty)
    }

    @Test func theLinesConnectingTwoStations() {
        func ids(_ originId: String, _ destinationId: String, _ dayType: DayType = .weekday) -> [String] {
            UserLines.linesConnecting(route(originId, destinationId), on: dayType).map(\.id).sorted()
        }
        // Tel Aviv University to Hadera West: not the Nahariya – Modi'in line, which runs through Hadera by day
        #expect(ids("3600", "3100") == ["2", "7"])
        // No line calls at both Karmiel and Jerusalem: the two that share stations, and not the one from Karmiel that
        // ends in Haifa
        #expect(ids("1840", "680") == ["3X", "7"])
        #expect(ids("680", "1840") == ["3X", "7"])
        // No trains to Dimona at night: by another timetable, then
        #expect(ids("7300", "7500", .night) == ["8"])
        // Nor to Caesarea, which the Nahariya – Modi'in line runs through on every timetable: a change to line 2
        #expect(ids("1600", "2820", .night) == ids("1600", "2820", .weekday))
        #expect(ids("1600", "2820", .night).contains("2"))
        #expect(ids("3600", "0").isEmpty)
    }

    @Test func aStationsAlertsStartWithTheLinesOfTheRidersRoutes() {
        func ids(_ stationId: String, _ routes: UserRoute...) -> [String]? { UserLines.alertLineIds(at: stationId, for: routes) }
        // Tel Aviv University to Hadera West, whichever way round
        #expect(ids("3600", route("3600", "3100")) == ["2", "7"])
        #expect(ids("3600", route("3100", "3600")) == ["2", "7"])
        // Every route at the station counts, and only those
        #expect(ids("3600", route("680", "3600"), route("1600", "2100")) == ["7"])
        #expect(ids("3600", route("680", "3600"), route("3600", "3100")) == ["2", "7"])
        // With a change on the way, the lines of the leg from here
        #expect(ids("1840", route("1840", "680")) == ["3X"])
        #expect(ids("680", route("1840", "680")) == ["7"])
        // A station on none of the routes, or where every line is theirs, is followed on every line
        #expect(ids("3700", route("3600", "3100")) == nil)
        #expect(ids("3600") == nil)
        #expect(ids("7500", route("7300", "7500")) == nil)
    }

    @Test func theRidersLinesInTheOrderOfTheRoutesEachLineOnce() {
        let ids = UserLines.lineIds(for: [route("1600", "2100"), route("3600", "3700")])
        #expect(ids.first == "1")
        #expect(Set(ids).count == ids.count)
        // Straight from the stores
        let fromStores = UserLines.lineIds(
            plan: RoutePlan(originId: "1600", destinationId: "2100"),
            favorites: [FavoriteRoute(originId: "3600", destinationId: "3700")])
        #expect(fromStores == ids)
    }

    @Test func theLinesStationsBetweenTheTwoEndsInclusiveWhicheverWayRound() throws {
        let line1 = try #require(RailLines.line("1"))
        let stretch = ["2100", "2200", "2300", "2500", "2800"]
        #expect(line1.stretch(of: route("2100", "2800")) == stretch)
        #expect(line1.stretch(of: route("2800", "2100")) == stretch)
        #expect(line1.stretch(of: route("2100", "7300")).isEmpty)
    }

    @Test func aDisruptionConcernsTheRouteItOverlapsOrTheWholeLineWhenWorseThanMinorDelays() throws {
        let line1 = try #require(RailLines.line("1"))
        let rider = route("2100", "2800")
        // A stretch overlapping the rider's does; one elsewhere on the line doesn't
        #expect(line1.isConcerned(by: disruption("a", .partSuspended, ["2300", "2500", "2800", "2820"]), on: rider))
        #expect(!line1.isConcerned(by: disruption("b", .partSuspended, ["3600", "3700", "4600"]), on: rider))
        // The whole line counts when it is worse than minor delays
        #expect(line1.isConcerned(by: disruption("c", .severeDelays, nil), on: rider))
        #expect(!line1.isConcerned(by: disruption("d", .minorDelays, nil), on: rider))
        // Good news isn't a disruption
        #expect(!line1.isConcerned(by: disruption("e", .goodService, ["2300", "2500"]), on: rider))
    }

    @Test func theDisruptionsInTheRidersWayWorstFirstEachOnceAcrossRoutesOnTheSameLine() {
        let minor = disruption("minor", .minorDelays, ["2100", "2200"])
        let suspended = disruption("suspended", .suspended, ["2500", "2800"])
        let elsewhere = disruption("elsewhere", .severeDelays, ["300", "400"])
        // Line 2 doesn't reach Haifa, so what is wrong on it isn't the rider's concern
        let snapshot = Fix.snapshot([
            lineStatus("1", [minor, suspended, elsewhere]), lineStatus("2", [disruption("x", .suspended, nil)]),
        ])
        let found = UserLines.disruptions(in: snapshot, routes: [route("2100", "2800"), route("2200", "2500")])
        #expect(found.map(\.disruption.id) == ["suspended", "minor"])
        #expect(found.first?.status.lineId == "1")
        #expect(found.first?.route == route("2100", "2800"))
    }

    @Test func aTrainRunsOnTheLinesCallingAtAllItsStopsNotOnTheOthersAlongItsWay() {
        // The stopping train by the coast, which the fast line to Be'er Sheva runs beside, and the fast one
        #expect(UserLines.linesRunning(calls: ["2100", "2200", "2300", "2500", "2800", "3100"]).map(\.id) == ["1"])
        #expect(UserLines.linesRunning(calls: ["2200", "3500", "3600", "3700", "7320"]).contains { $0.id == "3X" })
        // Stops no line has together: the lines serving both ends
        #expect(UserLines.linesRunning(calls: ["1600", "5800", "2100"]).map(\.id) == ["1", "3"])
        #expect(UserLines.linesRunning(calls: []).isEmpty)
    }

    @Test func onlyTheTroubleOnATrainsOwnLinesAndWayConcernsIt() {
        let ahead = disruption("ahead", .partSuspended, ["2500", "2800"])
        let snapshot = Fix.snapshot([
            lineStatus("1", [disruption("elsewhere", .severeDelays, ["300", "400"]), ahead]),
            lineStatus("2", [disruption("beside", .suspended, ["2820", "3100"])]),
            lineStatus("3", [disruption("fast", .suspended, nil)]),
        ])
        let found = UserLines.disruptions(in: snapshot, calls: ["2100", "2200", "2300", "2500", "2800", "3100"])
        #expect(found.map(\.disruption.id) == ["ahead"])
        #expect(found.first?.status.lineId == "1")
    }

    @Test func nothingWithoutASnapshot() {
        #expect(UserLines.disruptions(in: nil, routes: [route("2100", "2800")]).isEmpty)
    }

    @Test func aLateTrainConcernsTheRouteOnlyWithBothEndsStillAhead() throws {
        let line1 = try #require(RailLines.line("1"))
        let rider = route("2100", "2800")
        func late(_ next: String?, to destination: String, status: AffectedTrainStatus = .delayed) -> Disruption {
            var delays = disruption("late", .severeDelays, nil)
            delays.trains = [
                AffectedTrain(
                    trainNumber: 1, status: status, originStationId: "1600", destinationStationId: destination,
                    departureTime: "2026-09-13T09:00:00", arrivalTime: "2026-09-13T11:00:00", delayMinutes: 20,
                    nextStationId: next)
            ]
            return delays
        }
        // Still to call at Haifa Center and then Binyamina: in the way
        #expect(line1.isConcerned(by: late("1400", to: "3100"), on: rider))
        // Already past Haifa Center, past Binyamina, or ending at Haifa Center: not
        #expect(!line1.isConcerned(by: late("2200", to: "3100"), on: rider))
        #expect(!line1.isConcerned(by: late("3100", to: "3600"), on: rider))
        #expect(!line1.isConcerned(by: late("1500", to: "2100"), on: rider))
        // Calling at both, but the other way
        #expect(!line1.isConcerned(by: late("3100", to: "1600"), on: rider))
        // A cancelled train counts for its whole run, from Nahariya
        #expect(line1.isConcerned(by: late("3100", to: "3600", status: .cancelled), on: rider))
        // A train off the line's stations can't be placed, so it counts
        #expect(line1.isConcerned(by: late("9999", to: "3100"), on: rider))
    }

    @Test func aPartlyCancelledTrainConcernsOnlyTheRidersItLeavesBehind() throws {
        let line1 = try #require(RailLines.line("1"))
        let replaced = Fix.partlyCancelled()
        // To or across Bat Galim, the train's way: in the way
        #expect(line1.isConcerned(by: replaced, on: route("1600", "3700")))
        #expect(line1.isConcerned(by: replaced, on: route("2100", "2200")))
        // Where it or its replacement runs, or the other way: not
        #expect(!line1.isConcerned(by: replaced, on: route("1600", "2100")))
        #expect(!line1.isConcerned(by: replaced, on: route("2300", "3700")))
        #expect(!line1.isConcerned(by: replaced, on: route("3700", "1600")))
        #expect(line1.isConcerned(by: Fix.partlyCancelled(replaced: false), on: route("2300", "3700")))
        // Badly late, it is also in the way of the riders it still takes, and of nobody going the other way
        var late = replaced
        late.trains[0].delayMinutes = 15
        #expect(line1.isConcerned(by: late, on: route("1600", "2100")))
        #expect(!line1.isConcerned(by: late, on: route("3700", "1600")))
    }

    @Test func theIconAlertsOnlyToTroubleInTheRidersWay() {
        let rider = [route("2100", "2800")]
        // Line 2 suspended and line 1 disrupted far from the rider: nothing to alert
        let elsewhere = Fix.snapshot([
            lineStatus("1", [disruption("far", .suspended, ["300", "400"])]),
            lineStatus("2", [disruption("x", .suspended, nil)]),
        ])
        #expect(UserLines.alertLevel(in: elsewhere, routes: rider) == nil)
        // Minor delays on the rider's stretch are orange, a suspension on it red
        let minor = Fix.snapshot([lineStatus("1", [disruption("minor", .minorDelays, ["2200", "2300"])])])
        #expect(UserLines.alertLevel(in: minor, routes: rider) == .minorDelays)
        let suspended = Fix.snapshot([
            lineStatus("1", [disruption("minor", .minorDelays, ["2200"]), disruption("cut", .suspended, ["2500"])])
        ])
        #expect(UserLines.alertLevel(in: suspended, routes: rider) == .severeDelays)
        #expect(UserLines.alertLevel(in: suspended, routes: []) == nil)
        #expect(UserLines.alertLevel(in: nil, routes: rider) == nil)
    }

    @Test func theTrafficLightIsGreenOrangeRedOrNothing() {
        #expect(ServiceStatusLevel.goodService.trafficLight == .goodService)
        #expect(ServiceStatusLevel.minorDelays.trafficLight == .minorDelays)
        #expect(ServiceStatusLevel.severeDelays.trafficLight == .severeDelays)
        #expect(ServiceStatusLevel.partSuspended.trafficLight == .severeDelays)
        #expect(ServiceStatusLevel.suspended.trafficLight == .severeDelays)
        #expect(ServiceStatusLevel.noService.trafficLight == nil)
        #expect(ServiceStatusLevel.unknown.trafficLight == nil)
    }
}

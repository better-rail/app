import Foundation
import Testing

@testable import BetterRailKit

/// `station-status.test.ts`
struct StationStatusTests {
    private typealias Fix = StatusFixture
    private let now = StatusFixture.now

    private func status(
        _ lines: [LineStatus]?, _ stationId: String, _ dayType: DayType,
        _ departures: Fetched<StationDepartures> = .unavailable
    ) -> StationStatus {
        StationStatus(
            snapshot: lines.map(Fix.snapshot), stationId: stationId, dayType: dayType, departures: departures, now: now)
    }

    @Test func theLinesCallingAtAStationFollowTheDaysTimetable() {
        // Savidor: on the Nahariya, Binyamina, Karmiel, Karmiel express and Herzliya lines on weekdays…
        let weekday = RailLines.calling(at: "3700", on: .weekday).map(\.id)
        #expect(weekday.contains("1"))
        #expect(weekday.contains("2"))
        #expect(weekday.contains("3X"))
        // …but line 3X doesn't run at the weekend, and at night only lines 1 and 7 run
        #expect(!RailLines.calling(at: "3700", on: .weekend).map(\.id).contains("3X"))
        #expect(RailLines.calling(at: "3700", on: .night).map(\.id).sorted() == ["1", "7"])
        // Herzliya: line 1 runs through it on weekdays without calling
        #expect(!RailLines.calling(at: "3500", on: .weekday).map(\.id).contains("1"))
        // Binyamina: line 3 runs through it on weekdays, and calls at the weekend
        #expect(!RailLines.calling(at: "2800", on: .weekday).map(\.id).contains("3"))
        #expect(RailLines.calling(at: "2800", on: .weekend).map(\.id).contains("3"))
        // University at night: both lines run through it
        #expect(RailLines.calling(at: "3600", on: .night).isEmpty)
    }

    @Test func withNoSnapshotNothingIsKnownAndALineMissingFromItHasNoTrains() {
        #expect(status(nil, "3700", .night).level == .unknown)
        let savidor = status([Fix.lineStatus("1", .goodService)], "3700", .night)
        #expect(savidor.lines.map(\.line.id) == ["1", "7"])
        #expect(savidor.lines.map(\.level) == [.goodService, .noService])
        #expect(savidor.level == .goodService)
        #expect(status([], "3700", .night).level == .noService)
    }

    @Test func aDisruptionNamingTheStationIsTheHeadlineAheadOfTheLinesOwnLevels() {
        let works = Fix.disruption("announcement:5800-5900", .partSuspended, ["5800", "5900"])
        let late = Fix.disruption("delays", .minorDelays, ["3700", "4600", "4900"], kind: .delays)
        let lines = [
            Fix.lineStatus("2", .partSuspended, [works]), Fix.lineStatus("6", .minorDelays, [late]),
            Fix.lineStatus("1", .goodService),
        ]

        // Ashdod: the works name it
        let ashdod = status(lines, "5800", .weekday)
        #expect(ashdod.level == .partSuspended)
        #expect(ashdod.disruptions.map(\.id) == ["announcement:5800-5900"])

        // Savidor: only the delays name it, though line 2 through it is part suspended elsewhere
        let savidor = status(lines, "3700", .weekday)
        #expect(savidor.level == .minorDelays)
        #expect(savidor.disruptions.map(\.id) == ["delays"])

        // Binyamina: nothing names it, so the worst of its lines that is a disruption
        let binyamina = status(lines, "2800", .weekday)
        #expect(binyamina.disruptions.isEmpty)
        #expect(binyamina.level == .partSuspended)
    }

    @Test func theStationsOwnNextTrainsDecideItsDelaysNotALateTrainElsewhereOnItsLines() {
        // Hod HaSharon Sokolov (1500) on line 1, whose trains are late somewhere along it
        let lines = [Fix.lineStatus("1", .minorDelays, [Fix.lateTrains(7)]), Fix.lineStatus("5", .goodService)]
        func level(_ trains: [StationDepartures.Train]) -> ServiceStatusLevel? {
            status(lines, "1500", .weekday, .loaded(Fix.board("1500", trains))).level
        }

        // One train here a few minutes late isn't news; nothing late here at all even less
        #expect(level([Fix.departure(101, 10, delay: 7), Fix.departure(103, 25)]) == .goodService)
        #expect(level([Fix.departure(103, 25)]) == .goodService)

        // Two late trains in the next hour are delays; one badly late, or one cancelled, is enough alone
        #expect(level([Fix.departure(101, 10, delay: 7), Fix.departure(103, 25, delay: 8)]) == .minorDelays)
        // Under seven minutes is not late enough to count
        #expect(level([Fix.departure(101, 10, delay: 6), Fix.departure(103, 25, delay: 6)]) == .goodService)
        #expect(level([Fix.departure(101, 10, delay: 18)]) == .severeDelays)
        #expect(level([Fix.departure(101, 10, cancelled: true)]) == .severeDelays)

        // Late trains more than an hour off don't count yet
        #expect(level([Fix.departure(101, 70, delay: 7), Fix.departure(103, 95, delay: 8)]) == .goodService)
    }

    @Test func aStationsOwnTrainsWeighInOnlyOnceTheyAreInAndTheLinesStandInWhenTheyCannotBeHad() {
        let lines = [Fix.lineStatus("1", .minorDelays, [Fix.lateTrains(7)])]
        // Loading: the headline waits rather than saying delays, then good
        let loading = status(lines, "1500", .weekday, .loading)
        #expect(loading.level == nil)
        #expect(loading.kind() == nil)
        #expect(loading.kind(stationClosed: true) == .closed)
        // Nothing late on the lines: no reason to wait
        #expect(status([Fix.lineStatus("1", .goodService)], "1500", .weekday, .loading).level == .goodService)
        // No board, or a board without the live feed: the lines' level, as before
        #expect(status(lines, "1500", .weekday, .unavailable).level == .minorDelays)
        let noFeed = Fix.board("1500", [Fix.departure(101, 10, delay: 7)], realtime: false)
        #expect(status(lines, "1500", .weekday, .loaded(noFeed)).level == .minorDelays)
    }

    @Test func whatNamesTheStationOrAStretchOfItsLineElsewhereStillCountsBesideItsOwnTrains() {
        let works = Fix.disruption("announcement:5800-5900", .partSuspended, ["5800", "5900"])
        let onTime = Fix.board("2800", [Fix.departure(221, 10)])
        // Binyamina: line 2 is part suspended past Ashdod, and its trains elsewhere are late
        let lines = [Fix.lineStatus("2", .partSuspended, [works, Fix.lateTrains(9)])]
        #expect(status(lines, "2800", .weekday, .loaded(onTime)).level == .partSuspended)
        // Ashdod: the works name it, whatever its board says
        #expect(status(lines, "5800", .weekday, .loading).level == .partSuspended)
        // A cancellation on a stretch naming the station beats a minor delay on the board
        let twoLate = Fix.board("2800", [Fix.departure(221, 10, delay: 7), Fix.departure(223, 25, delay: 8)])
        let named = [
            Fix.lineStatus(
                "2", .partSuspended, [Fix.disruption("cancellations:2800-3100", .partSuspended, ["2800", "3100"])])
        ]
        #expect(status(named, "2800", .weekday, .loaded(twoLate)).level == .partSuspended)
    }

    @Test func theNextTrainsLevelCountsCancelledAndLateTrainsAcrossLinesAndDirections() {
        var departures = Fix.board("3700", [])
        departures.lines = [
            StationDepartures.Line(
                lineId: "1",
                directions: [
                    StationDepartures.Direction(
                        towardsStationId: "2800", trains: [Fix.departure(101, 5, cancelled: true)])
                ]),
            StationDepartures.Line(
                lineId: "2",
                directions: [
                    StationDepartures.Direction(
                        towardsStationId: "5900", trains: [Fix.departure(202, 15, cancelled: true)])
                ]),
        ]
        #expect(departures.nextTrainsLevel(now: now) == .partSuspended)
        let fewMinutes = Fix.board("3700", [Fix.departure(101, 5, delay: 4), Fix.departure(103, 15, delay: 4)])
        #expect(fewMinutes.nextTrainsLevel(now: now) == nil)
    }

    @Test func theSameDisruptionOnTwoLinesIsListedOnceWorstFirst() {
        let shared = Fix.disruption("announcement:3500-3700", .suspended, ["3500", "3600", "3700"])
        let minor = Fix.disruption("delays", .minorDelays, ["3600"], kind: .delays)
        let snapshot = Fix.snapshot([
            Fix.lineStatus("1", .suspended, [minor, shared]), Fix.lineStatus("2", .suspended, [shared]),
        ])
        #expect(snapshot.disruptions(naming: "3600").map(\.id) == ["announcement:3500-3700", "delays"])
    }

    @Test func theCardsColourGreenOrangeRedPlannedWorksAndGrey() {
        let good = status([Fix.lineStatus("1", .goodService)], "1500", .weekday)
        #expect(good.kind() == .good)
        #expect(good.kind(stationClosed: true) == .closed)
        #expect(status([Fix.lineStatus("1", .minorDelays)], "1500", .weekday).kind() == .delays)
        #expect(status([Fix.lineStatus("1", .severeDelays)], "1500", .weekday).kind() == .delays)
        #expect(status([Fix.lineStatus("1", .partSuspended)], "1500", .weekday).kind() == .cancellations)
        #expect(status([], "1500", .night).kind() == .noService)
        #expect(status(nil, "1500", .night).kind() == .unknown)

        let works = Fix.disruption(
            "announcement:1500-1600", .partSuspended, ["1500", "1600"], source: .announcement)
        let live = Fix.disruption("cancellations", .partSuspended, ["1500", "1600"], kind: .cancellations)
        #expect(status([Fix.lineStatus("1", .partSuspended, [works])], "1500", .weekday).kind() == .planned)
        // Live cancellations naming the station aren't planned, even beside announced works on the line
        #expect(status([Fix.lineStatus("1", .partSuspended, [live, works])], "1500", .weekday).kind() == .cancellations)
    }

    @Test func aLoneCancelledTrainIsACancellationNotADelay() {
        let cancelled = Fix.disruption("cancellations", .severeDelays, nil, kind: .cancellations)
        let lines = [Fix.lineStatus("1", .severeDelays, [cancelled])]
        func kind(_ trains: StationDepartures.Train...) -> StationStatusKind? {
            status(lines, "1500", .weekday, .loaded(Fix.board("1500", trains))).kind()
        }
        #expect(kind(Fix.departure(101, 10, cancelled: true)) == .cancellations)
        #expect(kind(Fix.departure(101, 10, cancelled: true), Fix.departure(103, 25, delay: 18)) == .cancellations)
        // The cancelled train is elsewhere on the line, or too far off: only the station's own late one counts
        #expect(kind(Fix.departure(103, 25, delay: 18)) == .delays)
        #expect(kind(Fix.departure(103, 25, delay: 18), Fix.departure(105, 90, cancelled: true)) == .delays)
        #expect(kind(Fix.departure(103, 25)) == .good)
        // Without the board the lines stand in
        #expect(status(lines, "1500", .weekday, .unavailable).kind() == .cancellations)
        // Unless something else names the station
        let named = Fix.disruption("delays", .severeDelays, ["1500", "1600"], kind: .delays)
        #expect(
            status([Fix.lineStatus("1", .severeDelays, [named, cancelled])], "1500", .weekday, .unavailable).kind()
                == .delays)
    }

    /// `use-station-card-status.ts`: the headline, the kind and the open state in one
    @Test func theCardComposesTheHeadlineWithTheStationsPage() throws {
        let page = Data(
            """
            {"schemaVersion": 1, "stationId": "3700", "locale": "en", "name": "Tel Aviv Savidor Center", "closed": null,
             "notices": [], "parking": {"car": null, "carCost": null, "bike": null, "bikeCost": null},
             "entrances": [{"id": 1, "name": "Main", "address": null, "location": null, "services": [],
               "inactiveElevators": null,
               "hours": [{"kind": "entrance", "days": [1, 2, 3, 4, 5], "opens": "05:00", "closes": "13:20",
                          "allDay": false, "closed": false, "note": null}]}],
             "link": "https://www.rail.co.il/stations/3700", "fetchedAt": "2026-09-13T09:00:00.000Z"}
            """.utf8)
        var info = try JSONDecoder().decode(StationInfo.self, from: page)
        let snapshot = Fix.snapshot([Fix.lineStatus("1", .goodService)])

        // Sunday 13:00, with no day type given: the weekday timetable
        let card = StationCardStatus(
            snapshot: snapshot, stationId: "3700", departures: .unavailable, info: .loaded(info), now: now)
        #expect(card.dayType == .weekday)
        #expect(card.status.level == .goodService)
        #expect(card.kind == .good)
        #expect(card.clock == WallClock(day: 1, minutes: 13 * 60))
        #expect(card.openState == .open(until: "13:20"))
        #expect(card.openState?.badge(at: card.clock) == .closingSoon)

        // While the page loads the open state waits; without one it is unknown
        let loading = StationCardStatus(
            snapshot: snapshot, stationId: "3700", departures: .unavailable, info: .loading, now: now)
        #expect(loading.openState == nil)
        let missing = StationCardStatus(
            snapshot: snapshot, stationId: "3700", departures: .unavailable, info: .unavailable, now: now)
        #expect(missing.openState == .unknown)

        // A station its page says is closed is closed, whatever its lines do
        info.closed = StationInfo.Closure(until: nil, text: "Closed for works")
        let closed = StationCardStatus(
            snapshot: snapshot, stationId: "3700", dayType: .night, departures: .loading, info: .loaded(info), now: now)
        #expect(closed.kind == .closed)
        #expect(closed.dayType == .night)
    }
}

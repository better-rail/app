import Foundation
import Testing

@testable import BetterRailKit

/// `station-status.test.ts`
struct StationStatusTests {
    let lines = RailLines.bundled
    /// Israel's wall clock for the tests
    let now = IsraelTime.date(fromAPI: "2026-09-13T13:00:00")!

    func lineStatus(_ lineId: String, _ level: ServiceStatusLevel, _ disruptions: [Disruption] = []) -> LineStatus {
        let line = lines[lineId]!
        return LineStatus(
            lineId: lineId, level: level, disruptions: disruptions,
            trains: LineTrainCounts(active: 3, delayed: 0, cancelled: 0, maxDelayMinutes: 0),
            line: LineCatalogueEcho(
                badge: line.badge, color: line.color, name: .init(he: line.name.he, en: line.name.en),
                stationIds: line.stationIds))
    }

    func disruption(
        _ id: String, _ level: ServiceStatusLevel, _ stationIds: [String], _ kind: DisruptionKind = .suspension
    ) -> Disruption {
        Disruption(
            id: id, kind: kind, level: level,
            section: DisruptionSection(
                fromStationId: stationIds.first!, toStationId: stationIds.last!, stationIds: stationIds))
    }

    /// A naive wall-clock time some minutes from now
    func inMinutes(_ minutes: Int) -> String {
        let date = now.addingTimeInterval(TimeInterval(minutes * 60))
        let c = IsraelTime.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "%04d-%02d-%02dT%02d:%02d:00", c.year!, c.month!, c.day!, c.hour!, c.minute!)
    }

    func departure(_ trainNumber: Int, _ minutes: Int, _ delayMinutes: Int = 0, _ cancelled: Bool = false)
        -> StationDeparture
    {
        StationDeparture(
            trainNumber: trainNumber, time: inMinutes(minutes), delayMinutes: delayMinutes, platform: 1,
            destinationStationId: "2800", cancelled: cancelled, live: true)
    }

    func board(_ stationId: String, _ trains: [StationDeparture], realtime: Bool = true) -> StationDepartures {
        StationDepartures(
            stationId: stationId, generatedAt: "2026-09-13T10:00:00Z", realtime: .init(available: realtime),
            lines: [
                StationLineDepartures(
                    lineId: "1", directions: [StationDepartureDirection(towardsStationId: "2800", trains: trains)])
            ])
    }

    /// The live delays on a line, somewhere along it: no section, just the trains
    func lateTrains(_ delays: Int...) -> Disruption {
        Disruption(
            id: "delays", kind: .delays, level: delays.contains { $0 >= 15 } ? .severeDelays : .minorDelays,
            section: nil,
            trains: delays.enumerated().map { i, delay in
                AffectedTrain(
                    trainNumber: 100 + i, status: .delayed, originStationId: "2300", destinationStationId: "1300",
                    departureTime: inMinutes(-60), arrivalTime: inMinutes(60), delayMinutes: delay)
            },
            source: .realtime)
    }

    func snapshot(_ lines: [LineStatus]) -> ServiceStatusSnapshot {
        ServiceStatusSnapshot(
            generatedAt: "2026-09-13T10:00:00Z", serviceDate: "2026-09-13",
            realtime: .init(available: true, updatedAt: "2026-09-13T10:00:00Z"),
            network: .init(level: .goodService, counts: [:]), lines: lines)
    }

    func status(
        _ snapshot: ServiceStatusSnapshot?, _ stationId: String, _ dayType: DayType,
        _ departures: Loadable<StationDepartures?>
    ) -> StationStatus {
        StationStatusLogic.stationStatus(
            snapshot, stationId: stationId, dayType: dayType, departures: departures, now: now, lines: lines)
    }

    @Test func linesCallingAtAStationFollowTheDaysTimetable() {
        let weekday = lines.linesCalling(at: "3700", on: .weekday).map(\.id)
        #expect(weekday.contains("1"))
        #expect(weekday.contains("2"))
        #expect(weekday.contains("3X"))
        #expect(!lines.linesCalling(at: "3700", on: .weekend).map(\.id).contains("3X"))
        #expect(lines.linesCalling(at: "3700", on: .night).map(\.id).sorted() == ["1", "7"])
        // Herzliya: line 1 runs through it on weekdays without calling
        #expect(!lines.linesCalling(at: "3500", on: .weekday).map(\.id).contains("1"))
        #expect(lines.linesCalling(at: "3500", on: .weekend).map(\.id).contains("1"))
        #expect(lines.linesCalling(at: "4600", on: .night).isEmpty)
    }

    @Test func noSnapshotIsUnknownAndALineMissingFromItHasNoTrains() {
        #expect(status(nil, "3700", .night, .loaded(nil)).level == .unknown)
        let result = status(snapshot([lineStatus("1", .goodService)]), "3700", .night, .loaded(nil))
        #expect(result.lines.map(\.line.id) == ["1", "7"])
        #expect(result.lines.map(\.level) == [.goodService, .noService])
        #expect(result.level == .goodService)
        #expect(status(snapshot([]), "3700", .night, .loaded(nil)).level == .noService)
    }

    @Test func aDisruptionNamingTheStationIsTheHeadline() {
        let works = disruption("announcement:5800-5900", .partSuspended, ["5800", "5900"])
        let late = disruption("delays", .minorDelays, ["3700", "4600", "4900"], .delays)
        let snap = snapshot([
            lineStatus("2", .partSuspended, [works]), lineStatus("6", .minorDelays, [late]),
            lineStatus("1", .goodService),
        ])

        let ashdod = status(snap, "5800", .weekday, .loaded(nil))
        #expect(ashdod.level == .partSuspended)
        #expect(ashdod.disruptions.map(\.id) == ["announcement:5800-5900"])

        let savidor = status(snap, "3700", .weekday, .loaded(nil))
        #expect(savidor.level == .minorDelays)
        #expect(savidor.disruptions.map(\.id) == ["delays"])

        let binyamina = status(snap, "2800", .weekday, .loaded(nil))
        #expect(binyamina.disruptions.isEmpty)
        #expect(binyamina.level == .partSuspended)
    }

    @Test func theStationsOwnNextTrainsDecideItsDelays() {
        let snap = snapshot([lineStatus("1", .minorDelays, [lateTrains(7)]), lineStatus("5", .goodService)])
        func level(_ trains: [StationDeparture]) -> ServiceStatusLevel? {
            status(snap, "1500", .weekday, .loaded(board("1500", trains))).level
        }
        #expect(level([departure(101, 10, 7), departure(103, 25)]) == .goodService)
        #expect(level([departure(103, 25)]) == .goodService)
        #expect(level([departure(101, 10, 7), departure(103, 25, 6)]) == .minorDelays)
        #expect(level([departure(101, 10, 18)]) == .severeDelays)
        #expect(level([departure(101, 10, 0, true)]) == .severeDelays)
        // Late trains more than an hour off don't count yet
        #expect(level([departure(101, 70, 7), departure(103, 95, 8)]) == .goodService)
    }

    @Test func ownTrainsWeighInOnceTheyAreInAndTheLinesStandInWithoutThem() {
        let snap = snapshot([lineStatus("1", .minorDelays, [lateTrains(7)])])
        let loading = status(snap, "1500", .weekday, .loading)
        #expect(loading.level == nil)
        #expect(StationStatusLogic.kind(loading) == nil)
        #expect(StationStatusLogic.kind(loading, stationClosed: true) == .closed)
        #expect(status(snapshot([lineStatus("1", .goodService)]), "1500", .weekday, .loading).level == .goodService)
        #expect(status(snap, "1500", .weekday, .loaded(nil)).level == .minorDelays)
        #expect(
            status(snap, "1500", .weekday, .loaded(board("1500", [departure(101, 10, 7)], realtime: false))).level
                == .minorDelays)
    }

    @Test func whatNamesTheStationOrAStretchElsewhereStillCounts() {
        let works = disruption("announcement:5800-5900", .partSuspended, ["5800", "5900"])
        let onTime = board("2800", [departure(221, 10)])
        let snap = snapshot([lineStatus("2", .partSuspended, [works, lateTrains(9)])])
        #expect(status(snap, "2800", .weekday, .loaded(onTime)).level == .partSuspended)
        #expect(status(snap, "5800", .weekday, .loading).level == .partSuspended)
        let twoLate = board("2800", [departure(221, 10, 7), departure(223, 25, 6)])
        let named = snapshot([
            lineStatus("2", .partSuspended, [disruption("cancellations:2800-3100", .partSuspended, ["2800", "3100"])])
        ])
        #expect(status(named, "2800", .weekday, .loaded(twoLate)).level == .partSuspended)
    }

    @Test func nextTrainsLevelCountsAcrossLinesAndDirections() {
        var departures = board("3700", [])
        departures.lines = [
            StationLineDepartures(
                lineId: "1",
                directions: [StationDepartureDirection(towardsStationId: "2800", trains: [departure(101, 5, 0, true)])]),
            StationLineDepartures(
                lineId: "2",
                directions: [StationDepartureDirection(towardsStationId: "5900", trains: [departure(202, 15, 0, true)])]),
        ]
        #expect(StationStatusLogic.nextTrainsLevel(departures, now: now) == .partSuspended)
        #expect(
            StationStatusLogic.nextTrainsLevel(board("3700", [departure(101, 5, 4), departure(103, 15, 4)]), now: now)
                == nil)
    }

    @Test func theSameDisruptionOnTwoLinesIsListedOnceWorstFirst() {
        let shared = disruption("announcement:3500-3700", .suspended, ["3500", "3600", "3700"])
        let minor = disruption("delays", .minorDelays, ["3600"], .delays)
        let snap = snapshot([lineStatus("1", .suspended, [shared, minor]), lineStatus("2", .suspended, [shared])])
        #expect(
            StationStatusLogic.stationDisruptions(snap, stationId: "3600").map(\.id) == [
                "announcement:3500-3700", "delays",
            ])
    }

    @Test func theCardsColour() {
        func kind(_ snapshot: ServiceStatusSnapshot?, _ dayType: DayType = .weekday) -> StationStatusKind? {
            StationStatusLogic.kind(status(snapshot, "1500", dayType, .loaded(nil)))
        }
        let good = status(snapshot([lineStatus("1", .goodService)]), "1500", .weekday, .loaded(nil))
        #expect(StationStatusLogic.kind(good) == .good)
        #expect(StationStatusLogic.kind(good, stationClosed: true) == .closed)
        #expect(kind(snapshot([lineStatus("1", .minorDelays)])) == .delays)
        #expect(kind(snapshot([lineStatus("1", .severeDelays)])) == .delays)
        #expect(kind(snapshot([lineStatus("1", .partSuspended)])) == .cancellations)
        #expect(kind(snapshot([]), .night) == .noService)
        #expect(kind(nil, .night) == .unknown)

        var works = disruption("announcement:1500-1600", .partSuspended, ["1500", "1600"])
        works.source = .announcement
        let live = disruption("cancellations", .partSuspended, ["1500", "1600"], .cancellations)
        #expect(kind(snapshot([lineStatus("1", .partSuspended, [works])])) == .planned)
        #expect(kind(snapshot([lineStatus("1", .partSuspended, [live, works])])) == .cancellations)
    }

    @Test func dayTypeRollsOverAtThreeAndNightRunsUntilHalfPastFour() {
        func at(_ text: String) -> DayType { DayType.current(now: IsraelTime.date(fromAPI: text)!) }
        // 2026-09-13 is a Sunday
        #expect(at("2026-09-13T13:00:00") == .weekday)
        #expect(at("2026-09-14T02:00:00") == .night)
        #expect(at("2026-09-14T04:40:00") == .weekday)
        #expect(at("2026-09-18T13:00:00") == .weekend)
        // Friday's small hours are still the Thursday night trains; Sunday's are Saturday's service
        #expect(at("2026-09-18T02:00:00") == .night)
        #expect(at("2026-09-13T02:00:00") == .weekend)
    }

    @Test func dayTypeForALineOrStationFallsBackToTheFirstItRunsOn() {
        let weekdayNoon = IsraelTime.date(fromAPI: "2026-09-13T13:00:00")!
        let nightTime = IsraelTime.date(fromAPI: "2026-09-14T02:00:00")!
        #expect(lines.dayType(forLine: "2", now: weekdayNoon) == .weekday)
        #expect(lines.dayType(forLine: "2", now: nightTime) == .weekday)
        #expect(lines.dayType(forLine: "1", now: nightTime) == .night)
        // HaShalom: nothing calls at night
        #expect(lines.dayType(forStation: "4600", now: nightTime) == .weekday)
    }
}

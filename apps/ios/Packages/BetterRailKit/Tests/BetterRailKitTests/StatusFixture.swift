import Foundation

@testable import BetterRailKit

/// The values RN's service-status tests build by hand (`station-status.test.ts`, `user-lines.test.ts`)
enum StatusFixture {
    /// Israel's wall clock for the tests: Sunday 13 September 2026, 13:00
    static let now = IsraelTime.date(fromAPI: "2026-09-13T13:00:00") ?? .distantPast

    /// A wall-clock time some minutes from `now`, as the server sends them
    static func inMinutes(_ minutes: Int) -> String {
        let parts = IsraelTime.calendar.dateComponents(
            [.year, .month, .day, .hour, .minute], from: now.addingTimeInterval(TimeInterval(minutes) * 60))
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:00", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0,
            parts.minute ?? 0)
    }

    static func lineStatus(_ lineId: String, _ level: ServiceStatusLevel, _ disruptions: [Disruption] = []) -> LineStatus {
        LineStatus(
            lineId: lineId, level: level, disruptions: disruptions,
            trains: LineStatus.Trains(active: 3, delayed: 0, cancelled: 0, maxDelayMinutes: 0))
    }

    /// A disruption on a stretch of a line, or on the whole line when `stationIds` is nil
    static func disruption(
        _ id: String, _ level: ServiceStatusLevel, _ stationIds: [String]?, kind: DisruptionKind = .suspension,
        source: DisruptionSource? = nil
    ) -> Disruption {
        let section = stationIds.map {
            DisruptionSection(fromStationId: $0.first ?? "", toStationId: $0.last ?? "", stationIds: $0)
        }
        return Disruption(id: id, kind: kind, level: level, section: section, trains: [], source: source)
    }

    /// 121 to the airport ending in Haifa Center, and 8121 taking over from Hof HaCarmel: Bat Galim has neither.
    /// Without the replacement, nothing runs beyond Haifa Center.
    static func partlyCancelled(replaced: Bool = true) -> Disruption {
        let missed = replaced ? ["2200"] : ["2200", "2300", "2800", "3600", "3700", "4600", "4900", "8600"]
        var found = disruption(
            "partly", replaced ? .minorDelays : .severeDelays, missed, kind: .skippedStops, source: .realtime)
        found.partlyCancelled = true
        found.trains = [
            AffectedTrain(
                trainNumber: 121, status: .curtailed, originStationId: "1600", destinationStationId: "8600",
                departureTime: "2026-09-13T14:46:00", arrivalTime: "2026-09-13T16:48:00", delayMinutes: 0,
                actualDestinationStationId: "2100", skippedStationIds: missed)
        ]
        return found
    }

    static func departure(_ trainNumber: Int, _ minutes: Int, delay: Int = 0, cancelled: Bool = false)
        -> StationDepartures.Train
    {
        StationDepartures.Train(
            trainNumber: trainNumber, time: inMinutes(minutes), delayMinutes: delay, platform: 1,
            destinationStationId: "2800", cancelled: cancelled, live: true)
    }

    static func board(_ stationId: String, _ trains: [StationDepartures.Train], realtime: Bool = true)
        -> StationDepartures
    {
        StationDepartures(
            schemaVersion: 1, stationId: stationId, generatedAt: "2026-09-13T10:00:00Z",
            realtime: StationDepartures.Realtime(available: realtime),
            lines: [
                StationDepartures.Line(
                    lineId: "1", directions: [StationDepartures.Direction(towardsStationId: "2800", trains: trains)])
            ])
    }

    /// The live delays on a line, somewhere along it: no section, just the trains
    static func lateTrains(_ delays: Int...) -> Disruption {
        Disruption(
            id: "delays", kind: .delays, level: delays.contains { $0 >= 15 } ? .severeDelays : .minorDelays,
            section: nil,
            trains: delays.enumerated().map { index, delay in
                AffectedTrain(
                    trainNumber: 100 + index, status: .delayed, originStationId: "2300", destinationStationId: "1300",
                    departureTime: inMinutes(-60), arrivalTime: inMinutes(60), delayMinutes: delay)
            },
            source: .realtime)
    }

    static func snapshot(_ lines: [LineStatus]) -> ServiceStatusSnapshot {
        ServiceStatusSnapshot(
            schemaVersion: 1, generatedAt: "2026-09-13T10:00:00Z", serviceDate: "2026-09-13",
            realtime: ServiceStatusSnapshot.Realtime(available: true, updatedAt: "2026-09-13T10:00:00Z"),
            network: ServiceStatusSnapshot.Network(level: .goodService, counts: [:]), lines: lines)
    }
}

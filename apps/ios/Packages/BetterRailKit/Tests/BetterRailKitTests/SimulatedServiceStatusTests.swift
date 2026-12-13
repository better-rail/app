import Foundation
import Testing

@testable import BetterRailKit

/// `simulated-service-status.test.ts`
struct SimulatedServiceStatusTests {
    let lines = RailLines.bundled
    var snapshot: ServiceStatusSnapshot {
        SimulatedServiceStatus.snapshot(now: IsraelTime.date(fromAPI: "2026-09-11T18:30:00")!, lines: lines)
    }

    @Test func hasEveryLineEveryLevelAndEveryKind() {
        let snapshot = snapshot
        #expect(snapshot.lines.map(\.lineId).sorted() == lines.lines.map(\.id).sorted())
        let levels = Set(snapshot.lines.map(\.level))
        for level in [ServiceStatusLevel.goodService, .minorDelays, .severeDelays, .partSuspended, .suspended, .noService] {
            #expect(levels.contains(level))
        }
        let kinds = Set(snapshot.lines.flatMap { $0.disruptions.map(\.kind) })
        #expect(kinds == Set(DisruptionKind.allCases))
    }

    @Test func everySectionLiesAlongItsLine() {
        for line in snapshot.lines {
            let stationIds = lines[line.lineId]?.stationIds ?? []
            for disruption in line.disruptions {
                guard let section = disruption.section else { continue }
                let from = stationIds.firstIndex(of: section.fromStationId)
                let to = stationIds.firstIndex(of: section.toStationId)
                #expect(from != nil && to != nil)
                guard let from, let to else { continue }
                let stretch = Array(stationIds[min(from, to)...max(from, to)])
                if disruption.kind == .skippedStops {
                    #expect(stretch.filter { section.stationIds.contains($0) } == section.stationIds)
                } else {
                    #expect(section.stationIds == stretch)
                }
            }
        }
    }

    @Test func anAnnouncedDisruptionCarriesWhatTheCardShows() {
        let snapshot = snapshot
        let announced = snapshot.lines.flatMap(\.disruptions).filter { $0.source == .announcement }
        #expect(announced.count >= 2)
        let works = announced.first { $0.kind == .suspension }
        #expect(works?.reason?.en.contains("works") == true)
        #expect(works?.alternatives?.map(\.mode) == [.shuttle, .bus])
        #expect(works?.link?.hasPrefix("https://www.rail.co.il") == true)
        #expect(works?.validity == DisruptionValidity(from: "2026-09-11T06:30:00", to: "2026-09-13T18:30:00"))
        #expect(snapshot.announcements?.updatedAt == snapshot.generatedAt)
    }

    @Test func aLinesLevelIsItsWorstDisruptionsAndCountsFollowTheTrains() {
        let snapshot = snapshot
        for line in snapshot.lines {
            guard line.level.isDisrupted else {
                #expect(line.disruptions.isEmpty)
                continue
            }
            #expect(line.disruptions[0].level == line.level)
            for i in 1..<line.disruptions.count {
                #expect(line.disruptions[i - 1].level.compare(line.disruptions[i].level) >= 0)
            }
            let trains = line.disruptions.flatMap(\.trains)
            #expect(line.trains.delayed == trains.filter { $0.status == .delayed }.count)
            #expect(line.trains.cancelled == trains.filter { $0.status == .cancelled }.count)
            #expect(line.trains.active >= trains.count)
            for d in line.disruptions where d.kind == .extraTrains { #expect(d.level == .goodService) }
        }
        #expect(snapshot.network.level == .suspended)
        #expect(snapshot.network.counts.values.reduce(0, +) == snapshot.lines.count)
    }

    @Test func timesAreNaiveWallClockStringsAroundNow() {
        let snapshot = snapshot
        let train = snapshot.lines.first { $0.lineId == "1" }?.disruptions[1].trains[0]
        #expect(train?.departureTime == "2026-09-11T17:35:00")
        #expect(train?.arrivalTime == "2026-09-11T20:05:00")
        #expect(snapshot.serviceDate == "2026-09-11")
        #expect(snapshot.realtime.available)
    }

    @Test func theSnapshotRoundTripsThroughJSON() throws {
        let data = try JSONEncoder().encode(snapshot)
        #expect(try JSONDecoder().decode(ServiceStatusSnapshot.self, from: data) == snapshot)
    }

    @Test func unknownValuesFromANewerServerReadAsTheFallback() throws {
        let json = """
            {"id":"x","kind":"meteorStrike","level":"apocalypse","section":null,"trains":[],"source":"oracle"}
            """
        let disruption = try JSONDecoder().decode(Disruption.self, from: Data(json.utf8))
        #expect(disruption.kind == .delays)
        #expect(disruption.level == .unknown)
        #expect(disruption.source == .realtime)
    }
}

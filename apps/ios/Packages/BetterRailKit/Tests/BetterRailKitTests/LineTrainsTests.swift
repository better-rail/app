import Foundation
import Testing

@testable import BetterRailKit

/// The line page's one list of trains, and what each of them has to tell
struct LineTrainsTests {
    private func train(
        _ number: Int, _ status: AffectedTrainStatus, at time: String, delay: Int = 0, from: String = "1600",
        to: String = "8600"
    ) -> AffectedTrain {
        AffectedTrain(
            trainNumber: number, status: status, originStationId: from, destinationStationId: to,
            departureTime: "2026-09-13T\(time):00", arrivalTime: "2026-09-13T23:00:00", delayMinutes: delay)
    }

    private func disruption(_ id: String, _ kind: DisruptionKind, _ trains: [AffectedTrain], partly: Bool = false)
        -> Disruption
    {
        var found = StatusFixture.disruption(id, .severeDelays, nil, kind: kind, source: .realtime)
        found.trains = trains
        found.partlyCancelled = partly
        return found
    }

    @Test func trainsOfEveryDisruptionMakeOneListInTheOrderTheyLeave() {
        var lateStart = train(665, .skippingStops, at: "18:05", delay: 8)
        lateStart.actualOriginStationId = "2300"
        lateStart.actualDepartureTime = "2026-09-13T18:34:00"
        let status = StatusFixture.lineStatus(
            "1", .severeDelays,
            [
                disruption("partly", .skippedStops, [lateStart, train(662, .curtailed, at: "16:12")], partly: true),
                disruption("cancelled", .cancellations, [train(663, .cancelled, at: "17:05")]),
                disruption("delays", .delays, [train(667, .delayed, at: "19:05", delay: 9), train(664, .delayed, at: "17:12", delay: 12)]),
                disruption("extra", .extraTrains, [train(8001, .added, at: "18:20")]),
            ])
        let list = status.trainList
        // 665 goes by when it really sets out, after the 18:20
        #expect(list.entries.map(\.train.trainNumber) == [662, 663, 664, 8001, 665, 667])
        #expect(list.entries.map(\.kind) == [.partlyCancelled, .cancelled, .delayed, .added, .partlyCancelled, .delayed])
        #expect(list.kinds == [.partlyCancelled, .cancelled, .delayed, .added])
        #expect(list.count(of: .delayed) == 2)
        #expect(list.entries(of: .partlyCancelled).map(\.train.trainNumber) == [662, 665])
        #expect(list.entries(of: nil).count == 6)
        #expect(list.entries.first { $0.id == 665 }?.lateOrigin == "2300")
    }

    @Test func aTrainGoesByItsOwnStatusAndIsListedOnce() {
        var curtailed = train(121, .curtailed, at: "14:46", delay: 20)
        curtailed.actualDestinationStationId = "2100"
        let status = StatusFixture.lineStatus(
            "1", .severeDelays,
            [
                // A cancelled train filed among the delays is still a cancelled train
                disruption("delays", .delays, [train(116, .cancelled, at: "10:13"), train(121, .delayed, at: "14:46", delay: 20)]),
                disruption("curtailment", .curtailment, [curtailed]),
            ])
        let list = status.trainList
        #expect(list.entries.map(\.kind) == [.cancelled, .partlyCancelled])
        #expect(list.entries.last?.earlyDestination == "2100")
        #expect(StatusFixture.lineStatus("1", .goodService).trainList.entries.isEmpty)
    }

    @Test func aTrainWithAChangedRouteKnowsTheStationsItMisses() throws {
        let line = try #require(RailLines.line("1"))
        let ids = line.stationIds
        let last = try #require(ids.indices.last)
        let missed = { (train: AffectedTrain, kind: LineTrains.Kind) in
            LineTrains.Entry(train: train, kind: kind).missedSection(on: line)?.stationIds
        }
        // In the line's order, whichever way the train runs it
        var skipping = train(236, .skippingStops, at: "08:20", from: ids[last], to: ids[0])
        skipping.skippedStationIds = [ids[5], ids[2], ids[1], "no-such-station"]
        #expect(missed(skipping, .partlyCancelled) == [ids[1], ids[2], ids[5]])
        // One said only to end early misses what comes after, either way
        var curtailed = train(121, .curtailed, at: "14:46", from: ids[0], to: ids[last])
        curtailed.actualDestinationStationId = ids[last - 2]
        #expect(missed(curtailed, .partlyCancelled) == [ids[last - 1], ids[last]])
        curtailed.destinationStationId = ids[0]
        curtailed.actualDestinationStationId = ids[2]
        #expect(missed(curtailed, .partlyCancelled) == [ids[0], ids[1]])
        #expect(missed(train(7, .delayed, at: "14:46", delay: 9), .delayed) == nil)
        #expect(missed(train(8, .cancelled, at: "14:46"), .cancelled) == nil)
    }

    @Test func stationsApartOnTheLineAreSeparateRows() throws {
        let line = try #require(RailLines.line("2"))
        let north = ["2820", "3100", "3300", "3310", "3400", "3500"]
        #expect(line.rows(of: north + ["5150", "5800", "5900"]) == [north, ["5150"], ["5800", "5900"]])
        #expect(line.rows(of: ["5900", "5800", "3500", "3400"]) == [["5900", "5800"], ["3500", "3400"]])
        #expect(line.rows(of: line.stationIds) == [line.stationIds])
        #expect(line.rows(of: ["5900", "no-such-station"]) == [["5900"], ["no-such-station"]])
        #expect(line.rows(of: []).isEmpty)
    }

    @Test func aDisruptionWithMoreToTellThanItsTrainsHasANotice() {
        #expect(!disruption("delays", .delays, [train(1, .delayed, at: "10:00", delay: 9)]).hasNotice)
        #expect(StatusFixture.disruption("works", .partSuspended, ["3700", "4600"]).hasNotice)
        // A partly cancelled train's stretch is told on the train
        #expect(!StatusFixture.partlyCancelled().hasNotice)
        // So are the stations trains skip, but for an announcement of them
        var skipped = StatusFixture.disruption("skipped", .minorDelays, ["3700", "4600"], kind: .skippedStops, source: .realtime)
        #expect(skipped.hasNotice)
        skipped.trains = [train(1, .skippingStops, at: "10:00")]
        #expect(!skipped.hasNotice)
        skipped.source = .announcement
        #expect(skipped.hasNotice)
        var announced = disruption("announced", .delays, [])
        announced.link = "https://www.rail.co.il/updates"
        #expect(announced.hasNotice)
    }
}

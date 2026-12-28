import Foundation
import Testing

@testable import BetterRailKit

/// The line page's one list of trains, and the end of the line several of them leave out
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
        let list = status.trainList(on: nil)
        // 665 goes by when it really sets out, after the 18:20
        #expect(list.entries.map(\.train.trainNumber) == [662, 663, 664, 8001, 665, 667])
        #expect(list.entries.map(\.kind) == [.partlyCancelled, .cancelled, .delayed, .added, .partlyCancelled, .delayed])
        #expect(list.kinds == [.partlyCancelled, .cancelled, .delayed, .added])
        #expect(list.count(of: .delayed) == 2)
        #expect(list.entries(of: .partlyCancelled).map(\.train.trainNumber) == [662, 665])
        #expect(list.entries(of: nil).count == 6)
        #expect(list.entries.first { $0.id == 665 }?.lateOrigin == "2300")
        #expect(list.stretch == nil)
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
        let list = status.trainList(on: nil)
        #expect(list.entries.map(\.kind) == [.cancelled, .partlyCancelled])
        #expect(list.entries.last?.earlyDestination == "2100")
        #expect(StatusFixture.lineStatus("1", .goodService).trainList(on: nil).entries.isEmpty)
    }

    @Test func theEndOfTheLineSeveralTrainsLeaveOutIsOneStretch() throws {
        let line = try #require(RailLines.line("1"))
        let ids = line.stationIds
        let last = try #require(ids.indices.last)
        let partly = { (number: Int, from: Int, to: Int) -> AffectedTrain in
            var found = train(number, .skippingStops, at: "18:0\(number % 10)")
            found.notRunning = AffectedTrain.Stretch(fromStationId: ids[from], toStationId: ids[to])
            return found
        }
        let list = { (trains: [AffectedTrain]) in
            StatusFixture.lineStatus("1", .severeDelays, [disruption("partly", .skippedStops, trains, partly: true)])
                .trainList(on: line)
        }
        // Trains from either direction name the stretch from either end
        let start = try #require(list([partly(1, 0, 2), partly(2, 3, 0), partly(3, 1, 0)]).stretch)
        #expect(start == LineTrains.Stretch(fromStationId: ids[0], toStationId: ids[3]))
        let end = try #require(list([partly(1, last - 1, last), partly(2, last, last - 2)]).stretch)
        #expect(end == LineTrains.Stretch(fromStationId: ids[last], toStationId: ids[last - 2]))
        // One train tells of itself; the middle of the line, two separate stretches or the whole line aren't an end
        #expect(list([partly(1, 0, 2)]).stretch == nil)
        #expect(list([partly(1, 2, 3), partly(2, 3, 4)]).stretch == nil)
        #expect(list([partly(1, 0, 1), partly(2, last - 1, last)]).stretch == nil)
        #expect(list([partly(1, 0, last), partly(2, 0, 1)]).stretch == nil)
        // A station of another line isn't on this one's strip
        var elsewhere = partly(4, 0, 1)
        elsewhere.notRunning = AffectedTrain.Stretch(fromStationId: ids[0], toStationId: "no-such-station")
        #expect(list([elsewhere, partly(1, 0, 2)]).stretch == nil)
        #expect(list([elsewhere, partly(1, 0, 2), partly(2, 0, 1)]).stretch?.toStationId == ids[2])
    }

    @Test func theListsTrainsGoByTheWayTheyHeadAlongTheLine() throws {
        let line = try #require(RailLines.line("1"))
        let ids = line.stationIds
        let (first, last) = (try #require(ids.first), try #require(ids.last))
        let down = train(661, .delayed, at: "16:05", delay: 9, from: first, to: last)
        let up = train(662, .cancelled, at: "16:12", from: last, to: first)
        // Ends short of the terminus by its timetable, and still heads that way
        let short = train(663, .delayed, at: "17:05", delay: 9, from: first, to: ids[3])
        // Leaves the line's stations: it goes the way of the trains numbered even like it
        let away = train(664, .delayed, at: "17:12", delay: 9, from: first, to: "no-such-station")
        let list = StatusFixture.lineStatus("1", .severeDelays, [disruption("d", .delays, [down, up, short, away])])
            .trainList(on: line)

        // The way the line's name reads comes first
        let directions = LineTrains.directions(of: list.entries, on: line)
        #expect(directions.map(\.towardsStationId) == [last, first])
        #expect(directions.map { $0.entries.map(\.train.trainNumber) } == [[661, 663], [662, 664]])

        // A part of the list keeps the ways the whole of it knows
        let part = list.entries.filter { $0.train.trainNumber == 664 }
        #expect(LineTrains.directions(of: part, on: line, among: list.entries).map(\.towardsStationId) == [first])
        // With no line to go by, a train heads where it ends
        #expect(
            LineTrains.directions(of: list.entries, on: nil).map(\.towardsStationId)
                == [last, first, ids[3], "no-such-station"])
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
        var announced = disruption("announced", .delays, [])
        announced.link = "https://www.rail.co.il/updates"
        #expect(announced.hasNotice)
    }
}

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

    @Test func displayEntriesGroupBySeverityKeepingDepartureOrder() {
        let status = StatusFixture.lineStatus(
            "1", .severeDelays,
            [
                disruption("delays", .delays, [train(233, .delayed, at: "08:37", delay: 24), train(235, .delayed, at: "09:07", delay: 11)]),
                disruption("partly", .skippedStops, [train(236, .skippingStops, at: "08:39"), train(238, .skippingStops, at: "09:24")], partly: true),
                disruption("cancelled", .cancellations, [train(240, .cancelled, at: "09:57")]),
                disruption("extra", .extraTrains, [train(8001, .added, at: "08:50")]),
            ])
        #expect(status.trainList.displayEntries.map(\.train.trainNumber) == [240, 236, 238, 233, 235, 8001])
    }

    @Test func aTrainsStopsReflectLateStartEarlyEndSkippedAndReplacement() throws {
        let line = try #require(RailLines.line("2"))
        // Late starter northbound from Ashkelon (5900) to Binyamina (2800), starting at Ashdod (5800) and skipping Lod Ganei Aviv (5150)
        var lateStart = train(236, .skippingStops, at: "08:31", delay: 7, from: "5900", to: "2800")
        lateStart.actualOriginStationId = "5800"
        lateStart.actualDepartureTime = "2026-09-13T08:39:00"
        lateStart.skippedStationIds = ["5900", "5150"]
        let lateStops = LineTrains.Entry(train: lateStart, kind: .partlyCancelled).stops(on: line)
        #expect(lateStops.first?.stationId == "5900")
        #expect(lateStops.first?.calls == false)
        #expect(lateStops.first?.railBelowRuns == false)
        #expect(lateStops.first?.time == "2026-09-13T08:31:00")
        let ashdod = try #require(lateStops.first { $0.stationId == "5800" })
        #expect(ashdod.calls)
        #expect(ashdod.isEndpoint)
        #expect(!ashdod.railAboveRuns)
        #expect(ashdod.railBelowRuns)
        #expect(ashdod.time == "2026-09-13T08:39:00")
        let skippedMid = try #require(lateStops.first { $0.stationId == "5150" })
        #expect(!skippedMid.calls)
        #expect(skippedMid.railAboveRuns)
        #expect(skippedMid.railBelowRuns)
        // The map marks the one it runs through, not the one before it sets out
        #expect(LineTrains.Entry(train: lateStart, kind: .partlyCancelled).passedStops(on: line) == ["5150"])
        #expect(lateStops.last?.stationId == "2800")
        #expect(lateStops.last?.calls == true)
        #expect(lateStops.last?.isEndpoint == true)
        #expect(lateStops.last?.time == "2026-09-13T23:00:00")

        // Early terminator with a replacement train on line 1 (Nahariya -> Modi'in)
        let line1 = try #require(RailLines.line("1"))
        var replaced = train(121, .curtailed, at: "14:46", from: "1600", to: "400")
        replaced.actualDestinationStationId = "2200"
        replaced.replacement = AffectedTrain.Replacement(
            trainNumber: 8121, originStationId: "2300", destinationStationId: "400",
            departureTime: "2026-09-13T15:36:00")
        let entry = LineTrains.Entry(train: replaced, kind: .partlyCancelled)
        let segments = entry.runningSegments(on: line1)
        #expect(segments.count == 2)
        #expect(segments[0].first == "1600")
        #expect(segments[0].last == "2200")
        #expect(segments[1].first == "2300")
        #expect(segments[1].last == "400")
        #expect(entry.passedStops(on: line1).isEmpty)
        let stops = entry.stops(on: line1)
        let haifaCenter = try #require(stops.first { $0.stationId == "2200" })
        let hofHaCarmel = try #require(stops.first { $0.stationId == "2300" })
        #expect(haifaCenter.calls && haifaCenter.isEndpoint && haifaCenter.railAboveRuns && !haifaCenter.railBelowRuns)
        #expect(hofHaCarmel.calls && hofHaCarmel.isEndpoint && !hofHaCarmel.railAboveRuns && hofHaCarmel.railBelowRuns)
        #expect(hofHaCarmel.isReplacementStart)
        #expect(hofHaCarmel.time == "2026-09-13T15:36:00")
    }

    @Test func aTrainsStopsLeaveOutTheStationsItsLineRunsThrough() throws {
        // By day line 1 runs through Hadera West (3100) and Herzliya (3500)
        let line = try #require(RailLines.line("1"))
        var curtailed = train(121, .curtailed, at: "14:46", from: "1600", to: "400")
        curtailed.actualDestinationStationId = "2300"
        curtailed.skippedStationIds = ["3500", "3700"]
        let ids = LineTrains.Entry(train: curtailed, kind: .partlyCancelled).stops(on: line).map(\.stationId)
        #expect(!ids.contains("3100"))
        // This one was due in Herzliya
        #expect(ids.contains("3500") && ids.contains("3700"))
    }

    @Test func aTrainsStopsLeaveOutTheStationsItWasNotDueAtOnThePartItNoLongerRuns() throws {
        // Train 799 calls at Hadera West, Netanya, Herzliya and the university, but not at Bet Yehoshu'a (3400)
        let line = try #require(RailLines.line("7"))
        var lateStart = train(799, .skippingStops, at: "08:31", from: "3100", to: "680")
        lateStart.actualOriginStationId = "3700"
        lateStart.actualDepartureTime = "2026-09-13T09:05:00"
        lateStart.skippedStationIds = ["3100", "3300", "3500", "3600"]
        let stops = LineTrains.Entry(train: lateStart, kind: .partlyCancelled).stops(on: line)
        #expect(stops.prefix(5).map(\.stationId) == ["3100", "3300", "3500", "3600", "3700"])
        #expect(stops.prefix(5).map(\.calls) == [false, false, false, false, true])
        // Without word of the stations it misses, all of them stay
        lateStart.skippedStationIds = nil
        #expect(LineTrains.Entry(train: lateStart, kind: .partlyCancelled).stops(on: line).contains { $0.stationId == "3400" })
    }

    @Test func aTrainsStretchesAroundPassedStationsAreNotItsCallingSegments() throws {
        let line = try #require(RailLines.line("2"))
        var skipping = train(268, .skippingStops, at: "16:57", delay: 7, from: "5200", to: "2800")
        let segments = { (skipped: [String]) in
            skipping.skippedStationIds = skipped
            return LineTrains.Entry(train: skipping, kind: .partlyCancelled).callingSegments(on: line)
        }
        let found = segments(["5150", "4800", "3500", "3400", "2820"])
        #expect(found.map(\.first) == ["5200", "4900", "3310", "2800"])
        #expect(found.map(\.last) == ["5000", "3600", "3100", "2800"])
        // A stop between two passed stations stands alone
        #expect(segments(["3400", "3300"]).contains(["3310"]))
        #expect(segments([]) == [LineTrains.Entry(train: skipping, kind: .partlyCancelled).route(on: line)])
    }

    @Test func aTrainReplacedFromItsFirstStationShowsTheReplacementsTime() throws {
        let line = try #require(RailLines.line("1"))
        var replaced = train(121, .cancelled, at: "14:46", from: "1600", to: "400")
        replaced.replacement = AffectedTrain.Replacement(
            trainNumber: 8121, originStationId: "1600", destinationStationId: "400",
            departureTime: "2026-09-13T15:02:00")
        let stops = LineTrains.Entry(train: replaced, kind: .partlyCancelled).stops(on: line)
        #expect(stops.first?.time == "2026-09-13T15:02:00")
        #expect(stops.last?.calls == true)
        #expect(stops.last?.time == nil)
    }

    @Test func aLineSplitsRunningSegmentsAroundClosedStretches() throws {
        let line6 = try #require(RailLines.line("6"))
        let healthy = StatusFixture.lineStatus("6", .goodService)
        #expect(healthy.runningSegments(on: line6) == [line6.stationIds])

        let suspended = StatusFixture.lineStatus("6", .suspended)
        #expect(suspended.runningSegments(on: line6).isEmpty)

        let closure = StatusFixture.disruption(
            "works", .partSuspended, ["9800", "9000", "5800", "5900"], kind: .suspension, source: .announcement)
        let partial = StatusFixture.lineStatus("6", .partSuspended, [closure])
        let segments = partial.runningSegments(on: line6)
        #expect(segments.count == 2)
        #expect(segments[0].first == line6.stationIds.first)
        // Trains turn back at the two ends of the stretch, so they are still served
        #expect(segments[0].last == "9800")
        #expect(segments[1].first == "5900")
        #expect(segments[1].last == line6.stationIds.last)
    }

    @Test func aLineRunsToTheEndsOfWhatIsAnnouncedAndUpToWhatTheLiveFeedLeavesOut() throws {
        let line6 = try #require(RailLines.line("6"))
        let ids = line6.stationIds
        func ends(_ stationIds: [String], _ kind: DisruptionKind, from: String? = nil) -> [[String?]] {
            var closure = StatusFixture.disruption("c", .partSuspended, stationIds, kind: kind)
            if let from { closure.section?.fromStationId = from }
            return StatusFixture.lineStatus("6", .partSuspended, [closure]).runningSegments(on: line6).map { [$0.first, $0.last] }
        }
        // Two neighbours: both have trains, and none between them
        #expect(ends([ids[3], ids[4]], .suspension) == [[ids[0], ids[3]], [ids[4], ids[ids.count - 1]]])
        // Nobody turns back at the line's own end
        #expect(ends(Array(ids[..<3]), .suspension) == [[ids[2], ids[ids.count - 1]]])
        #expect(ends([ids[3], ids[4]], .cancellations) == [[ids[0], ids[2]], [ids[5], ids[ids.count - 1]]])
        #expect(ends(Array(ids[5...]), .curtailment) == [[ids[0], ids[4]]])
        // A single station left out goes with the last one served
        #expect(ends([ids[ids.count - 1]], .curtailment, from: ids[ids.count - 2]) == [[ids[0], ids[ids.count - 2]]])
    }
}

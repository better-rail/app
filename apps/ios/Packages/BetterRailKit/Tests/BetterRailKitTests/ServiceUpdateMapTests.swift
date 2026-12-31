import Foundation
import Testing

@testable import BetterRailKit

/// What the maps show of an announced change
struct ServiceUpdateMapTests {
    private func update(
        _ lineIds: [String], cutting cuts: [(line: String, from: String, to: String)] = [], closed: [String] = [],
        stations: [String] = []
    ) throws -> ServiceUpdate {
        let closures = cuts.map {
            #"{"lineId": "\#($0.line)", "section": {"fromStationId": "\#($0.from)", "toStationId": "\#($0.to)", "stationIds": ["\#($0.from)"]}}"#
        }
        let words = #"{"he": "א", "en": "A", "ru": "", "ar": ""}"#
        let json = """
            {"id": "u", "status": "upcoming", "prominent": false, "title": \(words), "summary": \(words), "details": [],
             "lineIds": \(lineIds), "closures": [\(closures.joined(separator: ","))], "closedStationIds": \(closed), "stationIds": \(stations),
             "validity": {"from": "2027-01-08T00:00:00", "to": null}}
            """
        return try JSONDecoder().decode(ServiceUpdate.self, from: Data(json.utf8))
    }

    // The works around Binyamina: each line cut at stations of its own
    private func works() throws -> ServiceUpdate {
        try update(
            ["1", "2", "3", "999"], cutting: [("1", "3100", "2300"), ("2", "2800", "3100"), ("3", "2300", "3500")],
            closed: ["2800", "2820"])
    }

    @Test func trainsRunUpToTheStationsTheyTurnBackAt() throws {
        let works = try works()
        #expect(works.lines.map(\.id) == ["1", "2", "3"])

        let line1 = try #require(RailLines.line("1"))
        let north = works.runningSegments(on: line1)
        #expect(north.map { [$0.first, $0.last] } == [["1600", "2300"], ["3100", line1.stationIds.last]])
        #expect(works.markedStations(on: line1) == ["2300", "2800", "2820", "3100"].filter(line1.stationIds.contains))

        // Cut at its own end: nothing runs there
        let line2 = try #require(RailLines.line("2"))
        #expect(works.runningSegments(on: line2).map(\.first) == ["3100"])
        #expect(works.markedStations(on: line2) == ["2800", "2820", "3100"])
    }

    @Test func aMapGoesToTheTrackThatIsClosedToEveryLine() throws {
        let works = try works()
        let line = { (id: String) in try #require(RailLines.line(id)) }
        let ends = { (stretches: [[String]]) in stretches.map { [$0.first, $0.last] } }
        // Line 3 doesn't call at Hadera West (3100), so it is cut as far as Herzliya: the others run on that part
        #expect(ends(works.closedStretches(on: try line("3"))) == [["2300", "3500"]])
        #expect(ends(works.focusStretches(on: try line("3"))) == [["2300", "2800"]])
        #expect(ends(works.focusStretches(on: try line("1"))) == [["2300", "3100"]])
        #expect(ends(works.focusStretches(on: try line("2"))) == [["2800", "3100"]])
        // Line 2 starts at Binyamina (2800) and still runs from there to Hadera West
        let south = try update(["1", "2"], cutting: [("1", "2800", "3500"), ("2", "3100", "3500")])
        #expect(ends(south.focusStretches(on: try line("1"))) == [["3100", "3500"]])
        #expect(ends(south.focusStretches(on: try line("2"))) == [["3100", "3500"]])
        // With no other line there, or one that runs all along, it is all of the line's own closure
        #expect(ends(try update(["3"], cutting: [("3", "2300", "3500")]).focusStretches(on: try line("3"))) == [["2300", "3500"]])
        #expect(ends(try update(["1", "3"], cutting: [("3", "2300", "3500")]).focusStretches(on: try line("3"))) == [["2300", "3500"]])
    }

    @Test func aStationClosedOnARunningLineIsMarkedOnIt() throws {
        let line2 = try #require(RailLines.line("2"))
        let update = try update(["2"], closed: ["2820", "9999"])
        #expect(update.runningSegments(on: line2) == [line2.stationIds])
        #expect(update.markedStations(on: line2) == ["2820"])
    }

    @Test func aChangeThatClosesNothingMarksTheLinesEnds() throws {
        let line2 = try #require(RailLines.line("2"))
        let update = try update(["2"])
        #expect(!update.hasClosures)
        #expect(update.markedStations(on: line2) == ["2800", line2.stationIds.last])
    }

    @Test func theMapGoesAgainToAChangeThatClosesSomethingElse() throws {
        let before = try update(["2"], cutting: [("2", "2800", "3100")])
        var reworded = before
        reworded.title = StatusText(he: "ב", en: "B", ru: "", ar: "")
        #expect(reworded.mapFocus == before.mapFocus)
        #expect(try update(["2"], cutting: [("2", "3100", "3300")]).mapFocus != before.mapFocus)
        #expect(try update(["2"], cutting: [("2", "2800", "3100")], closed: ["2820"]).mapFocus != before.mapFocus)
    }

    @Test func aMapGoesToTheOneStationAChangeWithNoLinesIsAbout() throws {
        #expect(try update([], stations: ["680"]).loneStationId == "680")
        #expect(try update([], stations: ["680", "2800"]).loneStationId == nil)
        #expect(try update(["2"], stations: ["2800"]).loneStationId == nil)
    }

    @Test func aWholeLineClosedAndStretchesThatMeet() throws {
        let line2 = try #require(RailLines.line("2"))
        let last = try #require(line2.stationIds.last)
        #expect(try update(["2"], cutting: [("2", "2800", last)]).runningSegments(on: line2).isEmpty)
        let two = try update(["2"], cutting: [("2", "3300", "3500"), ("2", "3100", "3300")])
        #expect(two.runningSegments(on: line2).map { [$0.first, $0.last] } == [["2800", "3100"], ["3500", last]])
        // A stretch between stations the line doesn't have takes nothing out
        #expect(try update(["2"], cutting: [("2", "1", "3300")]).runningSegments(on: line2) == [line2.stationIds])
    }
}

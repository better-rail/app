import Foundation
import Testing

@testable import BetterRailTracks

struct ServiceLinesTests {
    typealias Point = ServiceLines.Point

    let lines = ServiceLines.bundled!

    private func meters(_ a: TrackCoordinate, _ b: TrackCoordinate) -> Double {
        let (a, b) = (Point(a), Point(b))
        return hypot(a.x - b.x, a.y - b.y)
    }

    @Test func everyCatalogueLineIsOnTheNetwork() {
        #expect(lines.lines.count == 14)
        #expect(Set(lines.lines.map(\.id)).count == 14)
        // Every station of every line, the Eastern Railway's included
        #expect(lines.stations.count == 69)
    }

    @Test func linesRunFromTheirFirstStationToTheirLast() throws {
        let network = try #require(RailwayNetwork.bundled)
        // Zoomed right in, where a lane is a few meters: an end may be on another platform track than the pin's
        for path in lines.paths(metersPerPoint: 1, laneWidth: 3) {
            let line = try #require(lines.lines.first { $0.id == path.id })
            let first = try #require(network.trackCoordinate(ofStation: line.stations.first!))
            let last = try #require(network.trackCoordinate(ofStation: line.stations.last!))
            #expect(meters(path.coordinates.first!, first) < 60, "line \(line.id) starts away from its first station")
            #expect(meters(path.coordinates.last!, last) < 60, "line \(line.id) ends away from its last station")
        }
    }

    @Test func aStretchRunsBetweenTwoOfTheLinesStations() throws {
        let path = try #require(lines.paths(metersPerPoint: 20, laneWidth: 3).first { $0.id == "1" })
        let line = try #require(lines.lines.first { $0.id == "1" })
        let (from, to) = (line.stations[2], line.stations[5])
        let stretch = try #require(path.coordinates(from: from, to: to))
        // Ends at the stations, on the line's own lane, and is the same stretch whichever station comes first
        #expect(meters(stretch.first!, path.coordinate(ofStation: from)!) < 1)
        #expect(meters(stretch.last!, path.coordinate(ofStation: to)!) < 1)
        #expect(path.coordinates(from: to, to: from) == stretch)
        #expect(stretch.count < path.coordinates.count)
        let middle = try #require(ServiceLines.middle(of: stretch))
        #expect(path.distance(to: middle) < 1)
        #expect(meters(middle, stretch.first!) > 500)
        // A station the line doesn't call at
        #expect(path.coordinates(from: from, to: 999_999) == nil)
    }

    @Test func someOfTheLinesCloseUpOverTheLanesOfTheOthers() throws {
        let network = try #require(RailwayNetwork.bundled)
        // Haifa's line to Modi'in and the one to Be'er Sheva share the coast's track with several others
        let few = lines.only(["1", "3"])
        #expect(few.lines.map(\.id) == ["1", "3"])
        let telAviv = try #require(network.trackCoordinate(ofStation: 3700))
        func distances(_ lines: ServiceLines) -> [Double] {
            lines.paths(metersPerPoint: 20, laneWidth: 5).filter { ["1", "3"].contains($0.id) }.map { $0.distance(to: telAviv) }
        }
        // Two lanes of 100 m centered on the track: each about 50 m off it, not out where it was in the full ribbon
        #expect(distances(few).allSatisfy { $0 < 90 })
        #expect(try #require(distances(lines).max()) > 90)
        // A line alone is on the track itself
        let alone = try #require(lines.only(["1"]).paths(metersPerPoint: 20, laneWidth: 5).first)
        #expect(alone.distance(to: telAviv) < 30)
    }

    @Test func aStationIsOnItsLinesAndFarFromTheOthers() throws {
        let network = try #require(RailwayNetwork.bundled)
        let paths = lines.paths(metersPerPoint: 20, laneWidth: 3)
        // Dimona: only its own line comes near
        let dimona = try #require(network.trackCoordinate(ofStation: 7500))
        let near = paths.filter { $0.distance(to: dimona) < 200 }.map(\.id)
        let calling = lines.lines.filter { $0.stations.contains(7500) }.map(\.id)
        #expect(!calling.isEmpty)
        #expect(Set(near) == Set(calling))
    }

    @Test func linesSharingATrackRunALaneApart() throws {
        // Nahariya – Modi'in and Nahariya – Be'er Sheva leave Nahariya together, in neighbouring lanes
        let paths = lines.paths(metersPerPoint: 10, laneWidth: 3)
        let modiin = try #require(paths.first { $0.id == "1" }?.coordinates.first)
        let beerSheva = try #require(paths.first { $0.id == "3" }?.coordinates.first)
        #expect(abs(meters(modiin, beerSheva) - 30) < 1)
    }

    @Test func aWiderViewNeedsFewerPoints() {
        let count = { (scale: Double) in lines.paths(metersPerPoint: scale, laneWidth: 3).reduce(0) { $0 + $1.coordinates.count } }
        #expect(count(400) < count(10) / 2)
    }

    @Test func linesOfAnotherNetworkAreRefused() throws {
        let network = try #require(RailwayNetwork.bundled)
        let other = Data(#"{"network":"1970-01-01T00:00:00Z","lines":[]}"#.utf8)
        #expect(throws: ServiceLines.Failure.networkMismatch) { try ServiceLines(data: other, network: network) }
    }

    @Test func aLineLeavingTheOthersPeelsOffTheirEdge() throws {
        // Herzliya – Be'er Sheva runs through Tel Aviv on the ribbon's west edge and leaves it at HaHagana for Holon.
        // Its own track runs beside the others' for a while yet: it must not slide over them on the way out.
        let paths = lines.paths(metersPerPoint: 10, laneWidth: 4)
        let leaving = try #require(paths.first { $0.id == "6" })
        let neighbour = try #require(paths.first { $0.id == "5" })
        let stretch = try #require(leaving.coordinates(from: 4600, to: 4640))
        let nearest = stretch.map { neighbour.distance(to: $0) }.min()!
        // A lane is 40 m here; the lines are drawn most of one wide
        #expect(nearest > 30, "\(nearest) m from its neighbour")
    }

    @Test func linesDrawnWithoutTheOthersCloseUpAroundTheTrack() throws {
        let network = try #require(RailwayNetwork.bundled)
        // Lines 2 and 7 have others between them at Tel Aviv University
        let pair = lines.only(["2", "7"])
        #expect(pair.lines.map(\.id) == ["2", "7"])
        let paths = pair.paths(metersPerPoint: 10, laneWidth: 4)
        let mark = try #require(pair.marks(on: paths, reach: 60).first { $0.id == 3600 })
        let all = try #require(
            lines.marks(on: lines.paths(metersPerPoint: 10, laneWidth: 4), reach: 60).first { $0.id == 3600 })
        #expect(mark.lanes.count == 2)
        #expect(abs(mark.lanes[1].offset - mark.lanes[0].offset - 40) < 4, "a lane apart")
        #expect(meters(mark.coordinate, try #require(network.trackCoordinate(ofStation: 3600))) < 25)
        // In the order they had among the others, told from the same side of the track
        let west = { (mark: ServiceLines.StationMark) in
            mark.lanes.filter { ["2", "7"].contains($0.line) }
                .min { mark.coordinate(across: $0.offset).longitude < mark.coordinate(across: $1.offset).longitude }?.line
        }
        #expect(west(mark) == west(all))
        #expect(lines.only([]).lines.isEmpty)
    }

    @Test func aStationIsMarkedSquareToTheTrackOnItsLinesLanes() throws {
        // Tel Aviv Savidor Center, where most lines call side by side
        let paths = lines.paths(metersPerPoint: 10, laneWidth: 4)
        let mark = try #require(lines.marks(on: paths, reach: 60).first { $0.id == 3700 })
        #expect(mark.lanes.count > 4)
        #expect(mark.lanes.map(\.offset) == mark.lanes.map(\.offset).sorted())
        for lane in mark.lanes {
            let path = try #require(paths.first { $0.id == lane.line })
            // Each lane's end of the bar is on that line as drawn
            #expect(path.distance(to: mark.coordinate(across: lane.offset)) < 4, "line \(lane.line)")
        }
        // The bar's two ends are as far apart as their lanes, so it runs straight across
        let (first, last) = (try #require(mark.lanes.first), try #require(mark.lanes.last))
        let across = meters(mark.coordinate(across: first.offset), mark.coordinate(across: last.offset))
        #expect(abs(across - (last.offset - first.offset)) < 0.5)
        #expect(abs(first.offset + last.offset) < 0.5, "the middle is midway")
    }

    @Test func aClosedStretchIsCutOutOfTheLine() throws {
        let path = try #require(lines.paths(metersPerPoint: 40, laneWidth: 4).first { $0.id == "6" })
        let stations = try #require(lines.lines.first { $0.id == "6" }).stations
        let (from, to) = (stations[2], stations[4])
        let closed = try #require(path.coordinates(from: from, to: to))
        let open = path.coordinates(outside: [(from, to)])
        #expect(open.count == 2)
        // The pieces end where the closed stretch begins and ends, and start and end where the line does
        #expect(meters(try #require(open[0].last), closed[0]) < 1)
        #expect(meters(try #require(open[1].first), try #require(closed.last)) < 1)
        #expect(open[0].first == path.coordinates.first)
        #expect(open[1].last == path.coordinates.last)
        // Closed from its first station: nothing is left before it. Stations it doesn't have take nothing out.
        #expect(path.coordinates(outside: [(stations[0], stations[1])]).count == 1)
        #expect(path.coordinates(outside: [(-1, -2)]) == [path.coordinates])
        #expect(path.coordinates(outside: []) == [path.coordinates])
        #expect(path.coordinates(outside: [(try #require(stations.first), try #require(stations.last))]).isEmpty)
    }

    @Test func aMarkLeavesALineThatDoesNotCallUncovered() {
        let mark = ServiceLines.StationMark(
            id: 1,
            lanes: [("a", -60.0), ("b", -20.0), ("c", 60.0)].map { ServiceLines.StationMark.Lane(line: $0.0, offset: $0.1) },
            middle: Point(x: 0, y: 0), normal: Point(x: 1, y: 0))
        // Lanes are 40 m apart: nothing calls on the one at 20 m
        #expect(mark.runs(gap: 60) == [-60.0...(-20.0), 60.0...60.0])
        #expect(mark.runs(of: ["a", "c"], gap: 60) == [-60.0...(-60.0), 60.0...60.0])
        #expect(mark.runs(of: ["b"], gap: 60) == [-20.0...(-20.0)])
        #expect(mark.runs(of: [], gap: 60).isEmpty)
    }

    @Test func linesAreRoundedOffForTheZoom() throws {
        // Through Tel Aviv, no corner between points a few meters apart: curves, not every set of points on the way
        let path = try #require(lines.paths(metersPerPoint: 10, laneWidth: 4).first { $0.id == "2" })
        let points = try #require(path.coordinates(from: 3600, to: 4900)).map(Point.init)
        var sharpest = 0.0
        for index in 1..<(points.count - 1) {
            let (inX, inY) = (points[index].x - points[index - 1].x, points[index].y - points[index - 1].y)
            let (outX, outY) = (points[index + 1].x - points[index].x, points[index + 1].y - points[index].y)
            guard hypot(inX, inY) > 5, hypot(outX, outY) > 5 else { continue }
            sharpest = max(sharpest, abs(atan2(inX * outY - inY * outX, inX * outX + inY * outY)))
        }
        #expect(points.count > 20)
        #expect(sharpest < 0.3, "a corner of \(sharpest) rad")
    }

    // MARK: - Geometry

    @Test func aTrackIsRoundedByItsMeanAlongItself() {
        // East, then north
        let track = ServiceLines.Track([Point(x: 0, y: 0), Point(x: 100, y: 0), Point(x: 100, y: 100)])
        #expect(track.length == 200)
        // The corner moves inside: the mean of ten meters before it and ten after
        let corner = track.rounded(at: 100, reach: 10)
        #expect(abs(corner.x - 97.5) < 1e-9)
        #expect(abs(corner.y - 2.5) < 1e-9)
        // A straight stays where it is, and so do the ends
        #expect(track.rounded(at: 50, reach: 10) == Point(x: 50, y: 0))
        #expect(track.rounded(at: 0, reach: 10) == Point(x: 0, y: 0))
        #expect(track.rounded(at: 200, reach: 10) == Point(x: 100, y: 100))
    }

    @Test func aLaneIsToTheLeftOfTravel() {
        // Heading east, left is north
        let east = [Point(x: 0, y: 0), Point(x: 100, y: 0), Point(x: 200, y: 0)]
        let moved = ServiceLines.offset(east, lanes: [2, 2, 2], halfLane: 5)
        #expect(moved == [Point(x: 0, y: 10), Point(x: 100, y: 10), Point(x: 200, y: 10)])
    }

    @Test func aChangeOfLaneIsASlide() {
        let lanes = ServiceLines.mean([0, 0, 0, 0, 2, 2, 2, 2], over: 1)
        #expect(lanes.first == 0)
        #expect(lanes.last == 2)
        #expect(abs(lanes[3] - 2.0 / 3) < 1e-9)
        #expect(abs(lanes[4] - 4.0 / 3) < 1e-9)
        #expect(ServiceLines.mean([1, 1, 1], over: 5) == [1, 1, 1])
    }

    @Test func aBendTighterThanTheLaneDoesNotLoop() {
        // East, around a half circle four meters across, and back west: moved fifty meters to its inside
        var hairpin = stride(from: 0.0, through: 100, by: 10).map { Point(x: $0, y: 0) }
        hairpin += (1..<10).map { Point(x: 100 + 2 * sin(Double($0) * .pi / 10), y: 2 - 2 * cos(Double($0) * .pi / 10)) }
        hairpin += stride(from: 100.0, through: 0, by: -10).map { Point(x: $0, y: 4) }
        let moved = ServiceLines.offset(hairpin, lanes: [Double](repeating: 10, count: hairpin.count), halfLane: 5)
        // The points that would have passed each other are gone, and the ends are still the ends
        #expect(moved.count < hairpin.count)
        #expect(moved.first == Point(x: 0, y: 50))
        #expect(moved.last == Point(x: 0, y: -46))
    }

    @Test func simplifyingKeepsTheShapeWithinTolerance() {
        let wavy = (0...100).map { Point(x: Double($0) * 10, y: $0 == 50 ? 30 : sin(Double($0)) * 0.5) }
        let simple = ServiceLines.simplified(wavy, tolerance: 2)
        #expect(simple.first == wavy.first)
        #expect(simple.last == wavy.last)
        #expect(simple.contains(Point(x: 500, y: 30)))
        #expect(simple.count < 10)
    }
}

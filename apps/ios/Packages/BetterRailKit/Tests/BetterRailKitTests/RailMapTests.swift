import Foundation
import Testing

@testable import BetterRailKit

/// `map-model.test.ts` for the parts of the map the app ports, the golden placement in
/// `packages/rail-lines/test-fixtures/placed-labels.json`, and `rail-map.tsx`'s framing.
struct RailMapTests {
    let map = RailMap.bundled!
    var model: RailMapModel { map.model(.weekday)! }

    func line(_ id: String, _ model: RailMapModel? = nil) -> MapLinePath { (model ?? self.model).line(id)! }

    // MARK: - the file

    @Test func readsEveryDayTypesMapFromTheBundledFile() {
        #expect(Set(map.models.keys) == Set(DayType.allCases))
        #expect(model.lines.map(\.lineId) == RailLines.bundled.lines.map(\.id))
        #expect(map.model(.night)!.lines.map(\.lineId) == ["1", "7"])
        #expect(model.constants.cornerRadius == 3)
        #expect(model.constants.labelSlides[.above] == [0, -1.5, 1.5, -3, 3])
        #expect(model.labels.map(\.stationId).sorted() == model.marks.map(\.stationId).sorted())
        #expect(map.light.background == "#FFFFFF")
        #expect(map.dark.background == "#0E1220")
        for line in model.lines { #expect(line.offsets.count == line.vertices.count) }
        // Every line the map draws has a lane rank, so the drawing order is the reference's
        for line in RailLines.bundled.lines { #expect(RailMapLayout.laneRank[line.id] != nil, "\(line.id)") }
    }

    /// `rail-map-theme.ts`' `paleColor`
    @Test func palesALinesColourTowardsTheBackground() {
        #expect(RailMapPalette.paleColor("#000000", background: "#FFFFFF") == "#999999")
        #expect(RailMapPalette.paleColor("#B1DB1F", background: "#FFFFFF") == "#e0f1a5")
        #expect(RailMapPalette.paleColor("#fff", background: "#0E1220", amount: 0) == "#ffffff")
        #expect(RailMapPalette.channels("#0E1220") == [14, 18, 32])
    }

    // MARK: - paths

    @Test func roundsBendsIntoArcsAndLeavesStraightRunsAlone() {
        let straight = [MapPoint(x: 0, y: 0), MapPoint(x: 0, y: 10), MapPoint(x: 0, y: 20)]
        #expect(RailMapGeometry.svgPathData(RailMapGeometry.roundedPath(straight, radius: 3)) == "M0 0 L0 10 L0 20")
        let bent = [MapPoint(x: 0, y: 0), MapPoint(x: 0, y: 10), MapPoint(x: 10, y: 10)]
        #expect(RailMapGeometry.svgPathData(RailMapGeometry.roundedPath(bent, radius: 2)) == "M0 0 L0 8 A2 2 0 0 0 2 10 L10 10")
        // A lane offset to the outside of the bend gets a larger radius; inside, a smaller one
        #expect(RailMapGeometry.svgPathData(RailMapGeometry.roundedPath(bent, offsets: [0, -1, 0], radius: 2)).contains("A3 3"))
        #expect(RailMapGeometry.svgPathData(RailMapGeometry.roundedPath(bent, offsets: [0, 1, 0], radius: 2)).contains("A1 1"))
        #expect(RailMapGeometry.svgPathData(RailMapGeometry.polyline(bent)) == "M0 0 L0 10 L10 10")
        #expect(RailMapGeometry.svgPathData(RailMapGeometry.roundedPath(bent, radius: 2, close: true)).hasSuffix("Z"))
        // The arc's corner is the bend's vertex, for Core Graphics' tangent arcs
        guard case .arc(let corner, let end, let radius, let sweep) = RailMapGeometry.roundedPath(bent, radius: 2)[2]
        else { Issue.record("no arc"); return }
        #expect(corner == bent[1] && abs(end.x - 2) < 1e-12 && end.y == 10 && radius == 2 && !sweep)
    }

    @Test func formatsNumbersAsJSDoes() {
        #expect(RailMapGeometry.format(40.5) == "40.5")
        #expect(RailMapGeometry.format(12) == "12")
        #expect(RailMapGeometry.format(-0.0001) == "0")
        #expect(RailMapGeometry.format(-0.525) == "-0.525")
        #expect(RailMapGeometry.format(2.0004999) == "2")
        #expect(RailMapGeometry.round3(-0.0005) == 0)
    }

    /// The tokens of SVG path data: each command letter with its numbers
    func tokens(_ d: String) -> [(String, [Double])] {
        var out: [(String, [Double])] = []
        for part in d.split(separator: " ") {
            if let first = part.first, first.isLetter {
                out.append((String(first), []))
                let rest = part.dropFirst()
                if !rest.isEmpty { out[out.count - 1].1.append(Double(rest)!) }
            } else {
                out[out.count - 1].1.append(Double(part)!)
            }
        }
        return out
    }

    /// The steps of a path that show: arcs of no size and segments that go nowhere left out (the reference draws a
    /// few at a lane doubling back, from vertices a hair apart that the file's rounding makes one)
    func visibleSteps(_ d: String) -> [(String, [Double])] {
        var out: [(String, [Double])] = []
        for (command, numbers) in tokens(d) {
            if command == "A" && numbers[0] < 0.01 { continue }
            if command == "L", let last = out.last?.1.suffix(2), last.count == 2,
                abs(last.first! - numbers[0]) < 0.01 && abs(last.last! - numbers[1]) < 0.01
            {
                continue
            }
            out.append((command, numbers))
        }
        return out
    }

    /// The lanes drawn from `vertices` + `offsets` follow the reference's `d`: the same commands, and every segment
    /// and arc ends where its counterpart does (the file's vertices are rounded to 0.001, so within a little of it)
    @Test func lanePathsFromTheVerticesMatchTheExportedPathData() {
        var identical = 0
        var total = 0
        for dayType in DayType.allCases {
            let model = map.model(dayType)!
            for line in model.lines {
                let commands = model.path(of: line)
                let ours = visibleSteps(RailMapGeometry.svgPathData(commands))
                let theirs = visibleSteps(line.d)
                #expect(ours.map(\.0) == theirs.map(\.0), "\(dayType) \(line.lineId)")
                guard ours.count == theirs.count else { continue }
                for (a, b) in zip(ours, theirs) {
                    #expect(a.1.count == b.1.count)
                    for (x, y) in zip(a.1, b.1) { #expect(abs(x - y) < 0.01, "\(dayType) \(line.lineId) \(a) vs \(b)") }
                }
                total += 1
                if RailMapGeometry.svgPathData(commands) == line.d { identical += 1 }
            }
        }
        #expect(total == 14 + 11 + 2)
        // Many come out character for character the same
        #expect(identical > 0)
    }

    @Test func cutsTheStretchOfALineBetweenTwoStationsInEitherOrderAlongTheLine() throws {
        let three = line("3")
        let forward = try #require(model.path(of: three, from: "3700", to: "5000"))
        #expect(model.path(of: three, from: "5000", to: "3700") == forward)
        #expect(model.path(of: three, from: "3700", to: "9999") == nil)
        let points = three.points(at: ["3700", "5000"])
        #expect(forward.first == .move(points[0]))
        #expect(forward.last == .line(points[1]))
        #expect(three.points(at: ["9999"]).isEmpty)

        let vertices = three.vertices(between: "3700", and: "5000")
        #expect(vertices.first == points[0])
        #expect(vertices.last == points[1])
        #expect(vertices.count > 2)
        #expect(three.vertices(between: "5000", and: "3700") == vertices)
        #expect(three.vertices(between: "3700", and: "9999").isEmpty)
    }

    @Test func widensAStretchByAStationEachWayAndFramesItHalfwayToTheNext() throws {
        let three = line("3")
        let stretch = try #require(model.stretch(of: three, from: "4600", to: "4900", extra: 1))
        #expect(stretch.stationIds == ["3700", "4600", "4900", "4800"])
        // Every station the lane passes, calling or not, nearest first
        #expect(
            stretch.before == [
                "3600", "3500", "3400", "3310", "3300", "3100", "2820", "2800", "2500", "2300", "2200", "2100", "1220",
                "1300", "700", "1400", "1500", "1600",
            ])
        #expect(stretch.after.first == "5150")
        #expect(stretch.after.last == "7320")
        #expect(stretch.vertices == three.vertices(between: "3700", and: "4800"))
        #expect(stretch.framed.count == stretch.vertices.count + 2)
        // Out to halfway to the next station on either side: between Tel Aviv University and Savidor, Holon
        // Junction and Bat Yam (a straight run, so halfway in y)
        let at = { (id: String) in three.vertices[three.stationIndex[id]!] }
        #expect(abs(stretch.framed[0].y - (at("3600").y + at("3700").y) / 2) < 1e-9)
        // At the line's end: a little past the end station, away from the stretch
        let end = try #require(model.stretch(of: three, from: "7300", to: "7320", extra: 1))
        #expect(end.after.isEmpty)
        #expect(end.stationIds == ["8550", "7300", "7320"])
        #expect(end.framed.last!.y == at("7320").y + model.constants.endStationRoom)
        #expect(model.stretch(of: three, from: "7300", to: "9999") == nil)
    }

    // MARK: - taps

    @Test func findsTheStationAndTheLineUnderATap() throws {
        let lod = try #require(model.stationPoint("5000"))
        #expect(model.nearestStation(to: lod, tolerance: 1)?.stationId == "5000")
        #expect(model.nearestStation(to: MapPoint(x: lod.x + 40, y: lod.y), tolerance: 1) == nil)
        // Just off the west end of Lod's capsule is line 9's lane
        let start = line("9").vertices[0]
        #expect(model.nearestLine(to: MapPoint(x: start.x - 2 * model.constants.cell, y: start.y), tolerance: 1)?.lineId == "9")
        #expect(model.nearestLine(to: MapPoint(x: -50, y: -50), tolerance: 1) == nil)
        // No station where no line calls: the junction south of the airport
        #expect(model.stationPoint("j-modiin") == nil)
        // A tap on a name selects its station; a marker wins over a name
        let ink = MapBox(left: 0, top: 0, right: 10, bottom: 2)
        #expect(model.station(at: MapPoint(x: 10.5, y: 1), labelInks: [("1600", ink)]) == "1600")
        #expect(model.station(at: MapPoint(x: 11, y: 1), labelInks: [("1600", ink)]) == nil)
        #expect(model.station(at: lod, labelInks: [("1600", MapBox(left: 0, top: 0, right: 200, bottom: 400))]) == "5000")
    }

    // MARK: - names

    @Test func shortensNamesForTheMap() {
        #expect(RailMapText.mapStationName("Tel Aviv - HaShalom", stationNameOnly: true) == "HaShalom")
        #expect(RailMapText.mapStationName("Tel Aviv - HaShalom", stationNameOnly: false) == "Tel Aviv - HaShalom")
        #expect(RailMapText.mapStationName("מרכזית המפרץ (לב המפרץ)", stationNameOnly: false) == "מרכזית המפרץ (לב המפרץ)")
        #expect(RailMapText.mapStationName("Be'er Sheva - North/University", stationNameOnly: true) == "North/\u{200B}University")
        #expect(RailMapText.nameParts("Petah Tikva - Segula") == ["Petah Tikva", "Segula"])
        #expect(RailMapText.nameParts("Herzliya") == nil)
    }

    @Test func setsHebrewAndArabicNamesLargerThanLatinOnes() {
        #expect(RailMapText.isRtlScript("הרצליה"))
        #expect(RailMapText.isRtlScript("هرتسليا"))
        #expect(!RailMapText.isRtlScript("Herzliya"))
        #expect(!RailMapText.isRtlScript("Герцлия"))
        #expect(RailMapText.nameFontSize("הרצליה", constants: model.constants) == 1.9)
        #expect(RailMapText.nameFontSize("Herzliya", constants: model.constants) == 1.9 * 0.85)
    }

    @Test func namesTheStationsAsTheMapShowsThem() {
        let stations = try? Stations.bundled.get()
        #expect(model.labelText(stationId: "8600", stationNameOnly: false, language: .hebrew, stations: stations) == "נתב״ג")
        #expect(model.labelText(stationId: "8600", stationNameOnly: false, language: .english, stations: stations) == "TLV Airport")
        #expect(model.labelText(stationId: "3500", stationNameOnly: false, language: .english, stations: stations) == "Herzliya")
        // Inside the Tel Aviv frame the city goes
        #expect(model.labelText(stationId: "3700", stationNameOnly: true, language: .english, stations: stations) == "Savidor Center")
    }

    @Test func putsALoneLinesTickBesideTheLineTowardsTheName() throws {
        let sderot = try #require(model.mark("9600"))
        #expect(sderot.lone)
        #expect(sderot.capsules.isEmpty)
        let p = sderot.lanes[0].point
        let tick = model.tick(for: sderot, side: .left)
        #expect(tick.from == MapPoint(x: p.x - model.constants.lineStroke / 2, y: p.y))
        #expect(abs(tick.to.x - (tick.from.x - model.constants.tickLength)) < 1e-12)
        #expect(model.tick(for: sderot, side: .below).to.y > p.y)
    }

    @Test func boxesANameOnEachSideOfItsAnchor() {
        let a = MapPoint(x: 10, y: 20)
        let size = MapSize(width: 4, height: 2)
        #expect(RailMapGeometry.labelBox(anchor: a, side: .left, size: size) == MapBox(left: 6, top: 19, right: 10, bottom: 21))
        #expect(RailMapGeometry.labelBox(anchor: a, side: .right, size: size) == MapBox(left: 10, top: 19, right: 14, bottom: 21))
        #expect(RailMapGeometry.labelBox(anchor: a, side: .above, size: size) == MapBox(left: 8, top: 18, right: 12, bottom: 20))
        #expect(RailMapGeometry.labelBox(anchor: a, side: .below, size: size) == MapBox(left: 8, top: 20, right: 12, bottom: 22))
    }

    // MARK: - placing names

    @Test func placesEveryNameBesideItsMarkerClearOfTheOtherNamesAndMarkers() {
        // A rough measure: names about eight units wide at the map's size, wrapped to the width given
        let placement = model.placeLabels { _, maxWidth in
            let lines = max(1, (8 / maxWidth).rounded(.up))
            return MapSize(width: min(8, maxWidth), height: lines * 2)
        }
        #expect(placement.labels.map(\.stationId).sorted() == model.marks.map(\.stationId).sorted())
        #expect(placement.frames.map(\.id) == ["haifa", "telaviv", "jerusalem", "beersheva"])
        for a in placement.labels {
            for b in placement.labels where a.stationId != b.stationId {
                #expect(!a.box.overlaps(b.box), "\(a.stationId) over \(b.stationId)")
            }
            for m in model.marks where m.stationId != a.stationId {
                #expect(!a.box.overlaps(m.clear), "\(a.stationId) over \(m.stationId)")
            }
        }
        // Names go on their preferred side where there is room: the trunk's on the left, Lod's on the right
        #expect(placement.labels.first { $0.stationId == "3700" }?.side == .left)
        #expect(placement.labels.first { $0.stationId == "5000" }?.side == .right)
    }

    /// `test-fixtures/placed-labels.json`, found by walking up from this file to the repository's root
    static func fixture() throws -> Data {
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while dir.path != "/" {
            let candidate = dir.appendingPathComponent("packages/rail-lines/test-fixtures/placed-labels.json")
            if FileManager.default.fileExists(atPath: candidate.path) { return try Data(contentsOf: candidate) }
            dir = dir.deletingLastPathComponent()
        }
        throw CocoaError(.fileNoSuchFile)
    }

    struct Fixture: Decodable {
        struct Label: Decodable {
            var stationId: String
            var side: LabelSide
            var anchor: MapPoint
            var maxWidth: Double
            var box: MapBox
        }
        struct Frame: Decodable {
            var id: String
            var box: MapBox
            var caption: MapPoint
        }
        struct Placed: Decodable {
            var labels: [Label]
            var frames: [Frame]
        }
        var placements: [String: [String: Placed]]
    }

    /// The fixture's fake measure: names' UTF-16 length × 0.55 × their size wide, wrapped into lines
    static func fakeMeasure(_ model: RailMapModel, _ language: AppLanguage) -> (String, Double) -> MapSize {
        let stations = try? Stations.bundled.get()
        return { stationId, maxWidth in
            let request = model.labels.first { $0.stationId == stationId }
            let text = model.labelText(
                stationId: stationId, stationNameOnly: request?.stationNameOnly ?? false, language: language,
                stations: stations)
            let size = RailMapText.nameFontSize(text, constants: model.constants)
            let full = Double(text.utf16.count) * 0.55 * size
            let lines = max(1, (full / maxWidth).rounded(.up))
            return MapSize(width: min(full, maxWidth), height: lines * model.constants.labelLineHeight * size)
        }
    }

    /// The port places every name where the TS reference does, given the same measure
    @Test(arguments: DayType.allCases, [AppLanguage.hebrew, .english])
    func placesTheNamesAsTheReferenceDoes(dayType: DayType, language: AppLanguage) throws {
        let fixture = try JSONDecoder().decode(Fixture.self, from: Self.fixture())
        let expected = try #require(fixture.placements[dayType.rawValue]?[language.rawValue])
        let model = map.model(dayType)!
        let placement = model.placeLabels(measure: Self.fakeMeasure(model, language))
        let r = RailMapGeometry.round3
        #expect(placement.labels.map(\.stationId) == expected.labels.map(\.stationId))
        for (ours, theirs) in zip(placement.labels, expected.labels) {
            #expect(ours.side == theirs.side, "\(ours.stationId)")
            #expect(r(ours.anchor.x) == theirs.anchor.x && r(ours.anchor.y) == theirs.anchor.y, "\(ours.stationId)")
            #expect(r(ours.maxWidth) == theirs.maxWidth, "\(ours.stationId)")
            #expect(
                abs(r(ours.box.left) - theirs.box.left) < 0.0015 && abs(r(ours.box.right) - theirs.box.right) < 0.0015
                    && abs(r(ours.box.top) - theirs.box.top) < 0.0015
                    && abs(r(ours.box.bottom) - theirs.box.bottom) < 0.0015, "\(ours.stationId)")
        }
        #expect(placement.frames.map(\.id) == expected.frames.map(\.id))
        for (ours, theirs) in zip(placement.frames, expected.frames) {
            #expect(abs(r(ours.box.left) - theirs.box.left) < 0.0015 && abs(r(ours.box.bottom) - theirs.box.bottom) < 0.0015)
            #expect(abs(r(ours.caption.x) - theirs.caption.x) < 0.0015 && abs(r(ours.caption.y) - theirs.caption.y) < 0.0015)
        }
    }

    // MARK: - disruptions

    func disruption(_ id: String, _ kind: DisruptionKind, _ stationIds: [String]) -> Disruption {
        Disruption(
            id: id, kind: kind, level: .partSuspended,
            section: DisruptionSection(fromStationId: stationIds.first!, toStationId: stationIds.last!, stationIds: stationIds))
    }

    @Test func collectsTheDisruptedStretchesOnTheLinesOnTheMap() {
        let status = [
            RailMapLineDisruptions(
                lineId: "3",
                disruptions: [
                    disruption("a", .suspension, ["4600", "4900"]), disruption("b", .skippedStops, ["5010"]),
                    Disruption(id: "c", kind: .delays, level: .minorDelays, section: nil),
                    disruption("d", .suspension, ["4600", "9999"]),
                ]),
            RailMapLineDisruptions(lineId: "nope", disruptions: [disruption("e", .suspension, ["4600", "4900"])]),
        ]
        let sections = model.disruptedSections(status)
        #expect(sections.map(\.key) == ["3:a", "3:b"])
        #expect(sections.map(\.fade) == [true, false])
        #expect(sections[0].path == model.path(of: line("3"), from: "4600", to: "4900"))
        #expect(model.disruptedSections(nil).isEmpty)
    }

    @Test func badgesTheAffectedLanesOfTheDisruptedStations() {
        let sections = model.disruptedSections([
            RailMapLineDisruptions(lineId: "3", disruptions: [disruption("a", .suspension, ["4600", "4900"])]),
            RailMapLineDisruptions(lineId: "2", disruptions: [disruption("b", .suspension, ["4600", "4900"])]),
        ])
        let badges = model.disruptionBadges(sections, selectedLineId: nil)
        // One badge per station: lines 2 and 3 aren't neighbours at Tel Aviv HaHagana, so two there
        #expect(Set(badges.map { String($0.key.split(separator: ":")[0]) }) == ["4600", "4900"])
        for badge in badges {
            #expect(badge.centre == MapPoint(x: (badge.from.x + badge.to.x) / 2, y: (badge.from.y + badge.to.y) / 2))
        }
        let lane3 = model.mark("4600")!.lanes.first { $0.lineId == "3" }!.point
        #expect(badges.contains { $0.from == lane3 || $0.to == lane3 })
        // A selection leaves only its own line's badges
        let onlyThree = model.disruptionBadges(sections, selectedLineId: "3")
        #expect(onlyThree.count == 2)
        #expect(onlyThree.allSatisfy { $0.from == $0.to })
        #expect(model.disruptionBadges(sections, selectedLineId: "7").isEmpty)
    }

    // MARK: - drawing order and selection

    @Test func drawsTheLinesWestToEastWithTheSelectedOneOnTop() {
        #expect(model.orderedLines(selectedLineId: nil).map(\.lineId) == ["9", "6", "5", "25", "2", "4", "3X", "3", "1", "7", "10", "12", "11", "8"])
        #expect(model.orderedLines(selectedLineId: "9").map(\.lineId).last == "9")
        #expect(model.orderedLines(selectedLineId: "9").count == model.lines.count)
        #expect(model.isOnSelectedLine(model.mark("680")!, selectedLineId: "7"))
        #expect(!model.isOnSelectedLine(model.mark("1600")!, selectedLineId: "7"))
        #expect(model.isOnSelectedLine(model.mark("1600")!, selectedLineId: nil))
        let halo = model.selectionHalo("5000")!
        #expect(halo.centre == model.mark("5000")!.centre)
        #expect(halo.radius > 1.1)
        #expect(model.selectionHalo("j-modiin") == nil)
    }

    // MARK: - framing

    @Test func showsTheWholeWidthOrZoomsInOnAStationOrALine() {
        let size = MapSize(width: 390, height: 700)
        let fit = 390 / (model.bounds.width + 2)
        let whole = model.initialViewport(size: size, insets: RailMapInsets(top: 100))
        #expect(whole == RailMapViewport(scale: fit, translateX: fit, translateY: 2 * fit + 100))
        let point = model.stationPoint("3700")!
        let station = model.pointViewport(size: size, point: point, insets: RailMapInsets(top: 100, bottom: 100))
        #expect(station.scale == fit * 3)
        #expect(abs(station.toPixels(point).x - 195) < 1e-9)
        #expect(abs(station.toPixels(point).y - 350) < 1e-9)
        let line7 = model.initialViewport(size: size, focus: line("7"))
        #expect(line7.scale >= fit * 0.9 && line7.scale <= fit * 6)
        let ys = line("7").vertices.map(\.y)
        #expect(abs(line7.toPixels(MapPoint(x: 0, y: (ys.min()! + ys.max()!) / 2)).y - 350) < 1e-9)
        #expect(abs(station.toMap(station.toPixels(point)).x - point.x) < 1e-9)
    }

    @Test func keepsTheDrawingInTheUncoveredPartOfTheView() {
        let size = MapSize(width: 390, height: 700)
        let insets = RailMapInsets(top: 100, bottom: 50)
        let fit = model.fitWidth(390)
        let far = model.clamped(RailMapViewport(scale: fit * 100, translateX: 5000, translateY: 5000), size: size, insets: insets)
        #expect(far.scale == fit * 6)
        let b = model.translationBounds(scale: far.scale, size: size, insets: insets)
        #expect(far.translateX == b.maxX && far.translateY == b.maxY)
        let near = model.clamped(RailMapViewport(scale: fit / 10, translateX: -5000, translateY: -5000), size: size, insets: insets)
        #expect(near.scale == fit * 0.9)
        // Zoomed out, the drawing stays within the view: pulled back to the furthest it may go
        let nb = model.translationBounds(scale: near.scale, size: size, insets: insets)
        #expect(near.translateX == nb.minX && near.translateY == nb.minY)
        #expect(nb.minX > 0 && nb.maxX == 195)
    }

    @Test func framesADisruptionsStretchAtAHeightMadeForIt() throws {
        let section = DisruptionSection(fromStationId: "4600", toStationId: "4900", stationIds: ["4600", "4900"])
        let height = model.sectionHeight(lineId: "3", section: section, width: 360, min: 170, max: 560)
        let stretch = try #require(model.focusStretch(lineId: "3", section: section))
        let xs = stretch.framed.map(\.x)
        let ys = stretch.framed.map(\.y)
        let scale = min(360 / (xs.max()! - xs.min()! + 44), model.fitWidth(360) * 2)
        #expect(height == min(max(((ys.max()! - ys.min()!) * scale).rounded(), 170), 560))
        #expect(model.sectionHeight(lineId: "3", section: section, width: 0, min: 170, max: 560) == 170)
        let elsewhere = DisruptionSection(fromStationId: "680", toStationId: "8600", stationIds: [])
        #expect(model.sectionHeight(lineId: "3", section: elsewhere, width: 360, min: 170, max: 560) == 170)
        // A long stretch is capped
        let long = DisruptionSection(fromStationId: "1600", toStationId: "7320", stationIds: [])
        #expect(model.sectionHeight(lineId: "3", section: long, width: 360, min: 170, max: 560) == 560)

        let view = model.sectionViewport(size: MapSize(width: 360, height: height), stretch: stretch.framed)
        #expect(abs(view.scale - scale) < 1e-9)
        // The framed stretch fills the picture's height, centred
        let top = view.toPixels(MapPoint(x: 0, y: ys.min()!)).y
        let bottom = view.toPixels(MapPoint(x: 0, y: ys.max()!)).y
        #expect(abs(top + bottom - height) < 1e-6)
    }

    @Test func pointsArrowsWhereTheLineGoesOnPastAPicture() throws {
        let one = line("1")
        let section = DisruptionSection(fromStationId: "2500", toStationId: "2800", stationIds: [])
        let stretch = try #require(model.focusStretch(lineId: "1", section: section))
        let width = 360.0
        let height = model.sectionHeight(lineId: "1", section: section, width: width, min: 170, max: 560)
        let size = MapSize(width: width, height: height)
        let view = model.sectionViewport(size: size, stretch: stretch.framed)
        var asked: [[String]] = []
        let exits = model.stretchExits(line: one, stretch: stretch, view: view, size: size, labelInks: []) {
            beyond, framed in
            asked.append(beyond)
            #expect(framed == stretch.stationIds)
            return beyond.first == "2200" ? "Haifa" : "Tel Aviv"
        }
        #expect(asked == [stretch.before, stretch.after])
        #expect(exits.map(\.edge) == [.top, .bottom])
        #expect(exits.map(\.label) == ["Haifa", "Tel Aviv"])
        for exit in exits {
            // Beside the line, clear of the arrowhead, and inside the view
            #expect(abs(exit.at - exit.x) >= RailMapFraming.exitArrow.width / 2 + RailMapFraming.exitGap - 1e-9)
            let name = Double(exit.label.utf16.count) * RailMapFraming.exitRow.letter
            #expect(exit.side == .right ? exit.at + name <= width : exit.at - name >= 0)
            #expect(exit.x > 0 && exit.x < width)
        }
        // A name in the arrow's row pushes it further out
        let topRowInk = view.toMap(MapPoint(x: exits[0].at + 2, y: 8))
        let pushed = model.stretchExits(
            line: one, stretch: stretch, view: view, size: size,
            labelInks: [MapBox(left: topRowInk.x, top: topRowInk.y, right: topRowInk.x + 2, bottom: topRowInk.y + 0.5)]
        ) { beyond, _ in beyond.first == "2200" ? "Haifa" : "Tel Aviv" }
        #expect(pushed[0].side == .left || pushed[0].at > exits[0].at)
        // Where the row beside the line is taken on both sides (the lanes fanning out south of Tel Aviv), no arrow
        let hagana = DisruptionSection(fromStationId: "4600", toStationId: "4900", stationIds: [])
        let three = line("3")
        let hStretch = try #require(model.focusStretch(lineId: "3", section: hagana))
        let hSize = MapSize(
            width: width, height: model.sectionHeight(lineId: "3", section: hagana, width: width, min: 170, max: 560))
        let hView = model.sectionViewport(size: hSize, stretch: hStretch.framed)
        #expect(model.stretchExits(line: three, stretch: hStretch, view: hView, size: hSize, labelInks: []) { _, _ in "Be'er Sheva" }.map(\.edge) == [.top])

        let arrow = RailMapModel.exitArrowhead(x: 100, edge: .top, height: height)
        #expect(arrow == [MapPoint(x: 100, y: 3), MapPoint(x: 105.5, y: 11), MapPoint(x: 100, y: 11 - 8 * 0.3), MapPoint(x: 94.5, y: 11)])
        #expect(RailMapModel.exitStub(x: 100, edge: .bottom, height: 200, width: 4) == MapBox(left: 98, top: 196, right: 102, bottom: 200))
        // No name, no arrow; none past the line's end
        #expect(model.stretchExits(line: one, stretch: stretch, view: view, size: size, labelInks: []) { _, _ in nil }.isEmpty)
        let end = try #require(model.focusStretch(lineId: "3", section: DisruptionSection(fromStationId: "7300", toStationId: "7320", stationIds: [])))
        let endView = model.sectionViewport(size: size, stretch: end.framed)
        let endExits = model.stretchExits(line: three, stretch: end, view: endView, size: size, labelInks: []) { _, _ in "x" }
        #expect(endExits.count <= 1)
        #expect(endExits.allSatisfy { $0.edge == .top })
    }
}

import BetterRailKit
import BetterRailUI
import CoreLocation
import Testing

@testable import BetterRail

/// The stations whose halls are on the map as 3D models
struct StationHallsTests {
    private let betYehoshua = StationModel.all.first { $0.stationId == "3400" }
    private let herzliya = StationModel.all.first { $0.stationId == "3500" }

    private func mark(_ id: Int, saturdays: [StationHours] = []) throws -> EntranceMark {
        let entrance = StationEntrance(
            id: id, name: "\(id)", location: .init(lat: 32.2624, lon: 34.8602),
            hours: [StationHours(kind: .entrance, days: [1, 2, 3, 4, 5], opens: "05:10", closes: "23:30")] + saturdays)
        return try #require(EntranceMark(entrance, at: WallClock(day: 7, minutes: 21 * 60), language: .english))
    }

    /// Its halls and labels, in the map of a phone 402 points wide, over its sheet
    private func fitsOnAPhone(_ model: StationModel, in language: AppLanguage) -> Bool {
        let marks = model.halls.flatMap(\.corners).map { TiltedView.Mark(model.place($0) * model.view, above: 12, below: 24) }
            + model.halls.compactMap(\.door).map {
                $0.label.mark(at: model.place($0.coordinate), in: language, widest: model.widestLabel, margin: 16)
            }
        return TiltedView(
            fitting: marks, in: CGRect(x: 24, y: 66, width: 354, height: 380), of: CGSize(width: 402, height: 874), heading: model.heading,
            pitch: StationModel.hallsPitch) != nil
    }

    /// Israel Railways has the eastern one, 602, to the west of the western one
    @Test func betYehoshuasEntrancesAreOnTheirOwnSidesOfTheTracks() throws {
        let model = try #require(betYehoshua)
        // On a Saturday night, when only the western one opens
        let marks = [try mark(602), try mark(603, saturdays: [StationHours(kind: .entrance, days: [7], opens: "19:40", closes: "23:30")])]
        #expect(marks.map { $0.badge == .closed } == [true, false])
        let (east, west) = (try #require(model.door(of: marks[0])), try #require(model.door(of: marks[1])))
        #expect(east.coordinate.longitude > west.coordinate.longitude)
        #expect(model.halls.map { $0.isClosed(marks) } == [false, true, false])
    }

    /// Side by side, they are only whole where the map can be far enough away for both of them: one 402 points wide, over its sheet
    @Test(arguments: AppLanguage.allCases)
    func betYehoshuasLabelsFitOnAPhone(language: AppLanguage) throws {
        #expect(fitsOnAPhone(try #require(betYehoshua), in: language))
    }

    /// Israel Railways has it some 20 meters to the north, at the other end of the hall
    @Test func allOfHerzliyaIsOpenWithItsOnlyEntrance() throws {
        let model = try #require(herzliya)
        let closed = try mark(656)
        let open = try mark(656, saturdays: [StationHours(kind: .entrance, days: [7], opens: "19:30", closes: "00:00")])
        #expect([closed.badge, open.badge] == [.closed, .open])
        let door = try #require(model.door(of: open))
        #expect([door.coordinate.latitude, door.coordinate.longitude] == [32.163669, 34.818517])
        #expect(door.label == .belowLeft)
        #expect(model.halls.map { $0.isClosed([open]) } == [false])
        #expect(model.halls.map { $0.isClosed([closed]) } == [true])
    }

    @Test(arguments: AppLanguage.allCases)
    func herzliyasLabelFitsOnAPhone(language: AppLanguage) throws {
        #expect(fitsOnAPhone(try #require(herzliya), in: language))
    }

    /// Israel Railways has one by the way out, and the other out on the platforms
    @Test(arguments: [("3100", 657, 32.438131, 34.899474), ("3900", 779, 32.444403, 34.95042)])
    func haderasStationsAreOpenWithTheirOnlyEntrances(stationId: String, entrance: Int, latitude: Double, longitude: Double) throws {
        let model = try #require(StationModel.all.first { $0.stationId == stationId })
        let closed = try mark(entrance)
        // Made-up hours: the eastern one is closed on Saturdays
        let open = try mark(entrance, saturdays: [StationHours(kind: .entrance, days: [7], opens: "19:15", closes: "00:00")])
        #expect([closed.badge, open.badge] == [.closed, .open])
        let door = try #require(model.door(of: open))
        #expect([door.coordinate.latitude, door.coordinate.longitude] == [latitude, longitude])
        #expect(model.halls.map { $0.isClosed([open]) } == [false])
        #expect(model.halls.map { $0.isClosed([closed]) } == [true])
    }

    @Test(arguments: ["3100", "3900"], AppLanguage.allCases)
    func haderasLabelsFitOnAPhone(stationId: String, language: AppLanguage) throws {
        #expect(fitsOnAPhone(try #require(StationModel.all.first { $0.stationId == stationId }), in: language))
    }

    /// Each by its own entrance, and the platforms between them while any is open
    @Test func haMifratsIsOpenWhereItsEntrancesAre() throws {
        let model = try #require(StationModel.all.first { $0.stationId == "1220" })
        // On a Saturday night, when only the main one opens
        let marks = [try mark(740, saturdays: [StationHours(kind: .entrance, days: [7], opens: "20:20", closes: "01:40")]), try mark(769), try mark(772)]
        #expect(marks.map { $0.badge == .closed } == [false, true, true])
        #expect(Set(model.halls.filter { $0.isClosed(marks) }.compactMap(\.door?.entrance)) == [769, 772])
        #expect(model.halls.filter { $0.door == nil }.map { $0.isClosed(marks) } == [false, false])
    }

    @Test(arguments: ["2300", "2200", "2100", "1220", "1300"], AppLanguage.allCases)
    func haifasLabelsFitOnAPhone(stationId: String, language: AppLanguage) throws {
        #expect(fitsOnAPhone(try #require(StationModel.all.first { $0.stationId == stationId }), in: language))
    }
}

import BetterRailKit
import BetterRailUI
import CoreLocation
import Testing

@testable import BetterRail

/// The stations whose halls are on the map as 3D models
struct StationHallsTests {
    private let betYehoshua = StationModel.all.first { $0.stationId == "3400" }

    private func mark(_ id: Int, saturdays: [StationHours] = []) throws -> EntranceMark {
        let entrance = StationEntrance(
            id: id, name: "\(id)", location: .init(lat: 32.2624, lon: 34.8602),
            hours: [StationHours(kind: .entrance, days: [1, 2, 3, 4, 5], opens: "05:10", closes: "23:30")] + saturdays)
        return try #require(EntranceMark(entrance, at: WallClock(day: 7, minutes: 21 * 60), language: .english))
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
        let model = try #require(betYehoshua)
        let marks = model.halls.compactMap(\.door).map {
            $0.label.mark(at: model.place($0.coordinate), in: language, widest: model.widestLabel, margin: 16)
        }
        let view = TiltedView(
            fitting: marks, in: CGRect(x: 24, y: 66, width: 354, height: 380), of: CGSize(width: 402, height: 874), heading: model.heading,
            pitch: StationModel.hallsPitch)
        #expect(view != nil)
    }
}

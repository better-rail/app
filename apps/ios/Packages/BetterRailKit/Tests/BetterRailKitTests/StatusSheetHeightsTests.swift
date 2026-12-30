import Testing

@testable import BetterRailKit

/// The sheet over the status map as the rider goes from page to page. A page that starts with "update" is on the map.
struct StatusSheetHeightsTests {
    private enum Height { case strip, half, full }

    private struct Sheet {
        var height = Height.full
        var heights = StatusSheetHeights<String, Height>()
        var place = StatusSheetHeights<String, Height>.Place(path: [], hasStation: false)

        mutating func go(_ path: String..., station: Bool = false) -> Height {
            let next = StatusSheetHeights<String, Height>.Place(path: path, hasStation: station)
            let isOnMap = path.last?.hasPrefix("update") == true
            if let new = heights.move(from: place, to: next, isOnMap: isOnMap, height: height, lowered: .half) { height = new }
            place = next
            return height
        }
    }

    @Test func aPageOnTheMapLowersTheSheetUntilBack() {
        var sheet = Sheet()
        #expect(sheet.go("update") == .half)
        #expect(sheet.go("update", "line") == .half)
        #expect(sheet.go("update") == .half)
        #expect(sheet.go() == .full)
        #expect(sheet.go(station: true) == .half)
        #expect(sheet.go() == .full)
    }

    @Test func aSheetHalfUpStaysAsTheRiderHasIt() {
        var sheet = Sheet(height: .half)
        #expect(sheet.go("update") == .half)
        sheet.height = .full
        #expect(sheet.go() == .full)
    }

    @Test func aStripComesUpForAStationAndGoesBack() {
        var sheet = Sheet(height: .strip)
        #expect(sheet.go(station: true) == .half)
        #expect(sheet.go() == .strip)
    }

    @Test func aPageOpenedFromAStationGoesBackToWhereTheStationWasOpened() {
        // The station's card closes as the page opens
        var sheet = Sheet()
        _ = sheet.go("line")
        #expect(sheet.go("line", station: true) == .half)
        #expect(sheet.go("line", "update") == .half)
        #expect(sheet.go("line") == .full)
    }

    @Test func eachOfSeveralOpenChangesHasItsOwnHeight() {
        var sheet = Sheet()
        #expect(sheet.go("update 1") == .half)
        _ = sheet.go("update 1", "line")
        sheet.height = .full
        #expect(sheet.go("update 1", "line", station: true) == .half)
        #expect(sheet.go("update 1", "line", "update 2") == .half)
        #expect(sheet.go("update 1", "line") == .full)
        sheet.height = .half
        #expect(sheet.go("update 1") == .half)
        #expect(sheet.go() == .full)
    }

    @Test func backPastSeveralPagesAtOnce() {
        var sheet = Sheet()
        _ = sheet.go("update 1")
        sheet.height = .full
        _ = sheet.go("update 1", "update 2")
        #expect(sheet.go() == .full)
    }

    @Test func aLineChosenOnTheMapKeepsTheSheetDown() {
        var sheet = Sheet()
        _ = sheet.go("update")
        sheet.heights.forget()
        #expect(sheet.go("line") == .half)
        #expect(sheet.go() == .half)
    }
}

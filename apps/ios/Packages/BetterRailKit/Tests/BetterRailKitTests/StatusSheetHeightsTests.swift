import Testing

@testable import BetterRailKit

/// The sheet over the status map as the rider goes from page to page, and opens stations' cards over them. A page that
/// starts with "update" is on the map.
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

    @Test func aStationLowersTheSheetUntilBack() {
        var sheet = Sheet()
        #expect(sheet.go(station: true) == .half)
        #expect(sheet.go() == .full)
        #expect(sheet.go("line") == .full)
        #expect(sheet.go("line", station: true) == .half)
        #expect(sheet.go("line") == .full)
    }

    @Test func aPageLeavesTheSheetAsTheRiderHasIt() {
        var sheet = Sheet()
        #expect(sheet.go("line") == .full)
        #expect(sheet.go("line", "train") == .full)
        sheet.height = .half
        #expect(sheet.go("line") == .half)
        #expect(sheet.go() == .half)
    }

    @Test func anUpdateLowersTheSheetUntilBack() {
        var sheet = Sheet()
        #expect(sheet.go("update") == .half)
        #expect(sheet.go("update", "line") == .half)
        #expect(sheet.go("update") == .half)
        #expect(sheet.go() == .full)
    }

    @Test func anUpdateComeBackToLeavesTheSheetAsTheRiderHasIt() {
        var sheet = Sheet()
        _ = sheet.go("update")
        _ = sheet.go("update", "line")
        sheet.height = .full
        #expect(sheet.go("update") == .full)
    }

    @Test func aSheetHalfUpStaysAsTheRiderHasItAfterAnUpdate() {
        var sheet = Sheet(height: .half)
        #expect(sheet.go("update") == .half)
        sheet.height = .full
        #expect(sheet.go() == .full)
    }

    @Test func anUpdateInAnothersPlaceLowersTheSheetToo() {
        var sheet = Sheet()
        _ = sheet.go("update 1")
        sheet.height = .full
        #expect(sheet.go("update 2") == .half)
        #expect(sheet.go() == .full)
    }

    @Test func anUpdateOpenedFromARaisedStationLowersTheSheet() {
        var sheet = Sheet(height: .half)
        _ = sheet.go("line")
        _ = sheet.go("line", station: true)
        // As high as the station's card was
        sheet.height = .full
        #expect(sheet.go("line", "update") == .half)
        #expect(sheet.go("line") == .half)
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

    @Test func aPageOpenedFromARaisedStationGoesBackToTheSheetHalfUp() {
        var sheet = Sheet(height: .half)
        _ = sheet.go("line")
        #expect(sheet.go("line", station: true) == .half)
        // As high as the station's card was
        sheet.height = .full
        #expect(sheet.go("line", "train") == .full)
        #expect(sheet.go("line") == .half)
    }

    @Test func eachOfSeveralStationsHasItsOwnHeight() {
        var sheet = Sheet()
        #expect(sheet.go("line 1", station: true) == .half)
        #expect(sheet.go("line 1", "update") == .half)
        sheet.height = .full
        #expect(sheet.go("line 1", "update", station: true) == .half)
        #expect(sheet.go("line 1", "update", "line 2") == .half)
        #expect(sheet.go("line 1", "update") == .full)
        sheet.height = .half
        #expect(sheet.go("line 1") == .full)
    }

    @Test func backPastSeveralPagesAtOnce() {
        var sheet = Sheet()
        _ = sheet.go(station: true)
        _ = sheet.go("line")
        sheet.height = .full
        _ = sheet.go("line", station: true)
        _ = sheet.go("line", "update")
        #expect(sheet.go() == .full)
    }

    @Test func aLineChosenOnTheMapKeepsTheSheetDown() {
        var sheet = Sheet()
        _ = sheet.go(station: true)
        sheet.heights.forget()
        #expect(sheet.go("line") == .half)
        #expect(sheet.go() == .half)
    }
}

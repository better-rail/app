import Foundation
import Testing

@testable import BetterRailKit

/// `station-hours.test.ts`
struct StationHoursTests {
    private static func hours(
        _ days: [Int], _ opens: String?, _ closes: String?, kind: StationHoursKind = .entrance, allDay: Bool = false,
        closed: Bool = false
    ) -> StationHours {
        StationHours(kind: kind, days: days, opens: opens, closes: closes, allDay: allDay, closed: closed)
    }

    private static func entrance(_ rows: [StationHours], id: Int = 1) -> StationEntrance {
        StationEntrance(id: id, name: "Entrance \(id)", hours: rows)
    }

    /// Tel Aviv HaShalom's northern entrance: weekdays to past midnight, Friday afternoon, Saturday night
    private static let hashalom = entrance([
        hours([1, 2, 3, 4, 5], "04:45", "00:15"),
        hours([6], "04:30", "16:00"),
        hours([7], "20:15", "01:30"),
        // The ticket office doesn't count towards the station being open
        hours([1, 2, 3, 4, 5], "06:00", "22:00", kind: .ticketOffice),
    ])

    private static func at(_ day: Int, _ clock: String) -> WallClock {
        WallClock(day: day, minutes: WallClock.minutes(of: clock) ?? 0)
    }

    private func state(_ entrances: [StationEntrance], _ day: Int, _ clock: String) -> OpenState {
        entrances.openState(at: Self.at(day, clock))
    }

    private func badge(_ entrance: StationEntrance, day: Int, minutes: Int) -> OpenBadge? {
        let clock = WallClock(day: day, minutes: minutes)
        return entrance.openState(at: clock).badge(at: clock)
    }

    private func opens(_ day: Int, _ time: String) -> OpenState { .closed(opensAt: OpenState.Opening(day: day, time: time)) }

    // MARK: Station open state

    @Test func openDuringTheDayUntilTheEntranceCloses() {
        #expect(state([Self.hashalom], 2, "12:00") == .open(until: "00:15"))
        #expect(state([Self.hashalom], 6, "10:00") == .open(until: "16:00"))
    }

    @Test func aSpanPastMidnightIsStillOpenInTheSmallHoursOfTheNextDay() {
        #expect(state([Self.hashalom], 3, "00:10") == .open(until: "00:15"))
        // Saturday night's trains, early Sunday
        #expect(state([Self.hashalom], 1, "01:00") == .open(until: "01:30"))
        #expect(state([Self.hashalom], 3, "00:20") == opens(3, "04:45"))
    }

    @Test func closedOnShabbatUntilSaturdayNightAndOnFridayNightToo() {
        #expect(state([Self.hashalom], 7, "12:00") == opens(7, "20:15"))
        #expect(state([Self.hashalom], 6, "18:00") == opens(7, "20:15"))
    }

    @Test func aroundTheClockClosedAllDayAndTheLatestOfSeveralEntrances() {
        let allDay = Self.entrance(
            [Self.hours([1, 2, 3, 4, 5], nil, nil, allDay: true), Self.hours([6, 7], nil, nil, closed: true)], id: 2)
        #expect(state([allDay], 1, "03:00") == .open(until: nil))
        #expect(state([allDay], 6, "03:00") == opens(1, "00:00"))

        let early = Self.entrance([Self.hours([1, 2, 3, 4, 5], "05:00", "20:00")], id: 3)
        let late = Self.entrance([Self.hours([1, 2, 3, 4, 5], "07:00", "23:00")], id: 4)
        #expect(state([early, late], 1, "06:00") == .open(until: "20:00"))
        #expect(state([early, late], 1, "12:00") == .open(until: "23:00"))
        #expect(state([early, late], 1, "22:00") == .open(until: "23:00"))
        #expect(state([early, late], 1, "23:30") == opens(2, "05:00"))
    }

    @Test func noEntranceHoursAtAllIsUnknown() {
        #expect(state([], 1, "12:00") == .unknown)
        let ticketOfficeOnly = Self.entrance([Self.hours([1], "06:00", "22:00", kind: .ticketOffice)])
        #expect(state([ticketOfficeOnly], 1, "12:00") == .unknown)
    }

    @Test func aWallClockIsReadOnIsraelsClock() throws {
        // Sunday 13 September 2026, 09:05 in Israel, wherever the phone is
        let date = try #require(IsraelTime.date(fromAPI: "2026-09-13T09:05:00"))
        #expect(WallClock(date) == WallClock(day: 1, minutes: 545))
        // 23:30 UTC on Saturday is already Sunday there
        let utc = try #require(try? Date("2026-09-12T23:30:00Z", strategy: .iso8601))
        #expect(WallClock(utc) == WallClock(day: 1, minutes: 2 * 60 + 30))
    }

    // MARK: Hours labels

    private static let names = ["", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private func dayName(_ day: Int) -> String { Self.names[day] }

    @Test func daysFoldIntoRanges() {
        #expect(StationHours.dayRangeLabel([1, 2, 3, 4, 5], dayName: dayName) == "Sun–Thu")
        #expect(StationHours.dayRangeLabel([6], dayName: dayName) == "Fri")
        #expect(StationHours.dayRangeLabel([6, 7], dayName: dayName) == "Fri–Sat")
        #expect(StationHours.dayRangeLabel([1, 3, 4, 5, 7], dayName: dayName) == "Sun, Tue–Thu, Sat")
        #expect(StationHours.dayRangeLabel([], dayName: dayName) == "")
    }

    @Test func theRowsOfOneKindComeInTheOrderOfTheWeek() {
        let entrance = Self.entrance([
            Self.hours([7], "20:15", "01:30"), Self.hours([1, 2, 3, 4, 5], "04:45", "00:15"),
            Self.hours([6], "04:30", "16:00"),
        ])
        #expect(entrance.hours(of: .entrance).map(\.days.first) == [1, 6, 7])
        #expect(Self.hashalom.hours(of: .ticketOffice).count == 1)
        #expect(Self.hashalom.hours(of: .customerService).isEmpty)
    }

    // MARK: The entrance's badge

    @Test func openWellBeforeClosing() {
        #expect(badge(Self.hashalom, day: 2, minutes: 12 * 60) == .open)
    }

    @Test func closingSoonWithinHalfAnHourOfClosingAcrossMidnightToo() {
        #expect(badge(Self.hashalom, day: 6, minutes: 15 * 60 + 31) == .closingSoon)
        #expect(badge(Self.hashalom, day: 6, minutes: 15 * 60 + 30) == .closingSoon)
        #expect(badge(Self.hashalom, day: 6, minutes: 15 * 60 + 29) == .open)
        #expect(badge(Self.hashalom, day: 2, minutes: 23 * 60 + 50) == .closingSoon)
        #expect(badge(Self.hashalom, day: 3, minutes: 5) == .closingSoon)
    }

    @Test func closedOutsideTheHours() {
        #expect(badge(Self.hashalom, day: 7, minutes: 12 * 60) == .closed)
        #expect(badge(Self.hashalom, day: 6, minutes: 16 * 60) == .closed)
    }

    @Test func aroundTheClockNeverClosesSoon() {
        let always = Self.entrance([Self.hours([1, 2, 3, 4, 5, 6, 7], nil, nil, allDay: true)])
        #expect(badge(always, day: 1, minutes: 23 * 60 + 59) == .open)
    }

    @Test func noHoursNoBadge() {
        #expect(badge(Self.entrance([]), day: 1, minutes: 600) == nil)
    }
}

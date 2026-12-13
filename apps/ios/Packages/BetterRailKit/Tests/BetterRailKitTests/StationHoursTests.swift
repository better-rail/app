import Foundation
import Testing

@testable import BetterRailKit

/// `station-hours.test.ts`
struct StationHoursTests {
    func hours(
        _ days: [Int], _ opens: String?, _ closes: String?, kind: StationHoursKind = .entrance, allDay: Bool = false,
        closed: Bool = false
    ) -> StationHours {
        StationHours(kind: kind, days: days, opens: opens, closes: closes, allDay: allDay, closed: closed)
    }

    func entrance(_ rows: [StationHours], id: Int = 1) -> StationEntrance {
        StationEntrance(id: id, name: "Entrance \(id)", hours: rows)
    }

    /// Tel Aviv HaShalom's northern entrance: weekdays to past midnight, Friday afternoon, Saturday night
    var hashalom: StationEntrance {
        entrance([
            hours([1, 2, 3, 4, 5], "04:45", "00:15"),
            hours([6], "04:30", "16:00"),
            hours([7], "20:15", "01:30"),
            // The ticket office doesn't count towards the station being open
            hours([1, 2, 3, 4, 5], "06:00", "22:00", kind: .ticketOffice),
        ])
    }

    func at(_ day: Int, _ clock: String) -> WallClock {
        WallClock(day: day, minutes: StationHoursLogic.minutes(of: clock))
    }

    func state(_ entrances: [StationEntrance], _ clock: WallClock) -> OpenState {
        StationHoursLogic.openState(entrances, at: clock)
    }

    func badge(_ entrance: StationEntrance, _ clock: WallClock) -> OpenBadge? {
        StationHoursLogic.badge(state([entrance], clock), at: clock)
    }

    @Test func openDuringTheDayUntilTheEntranceCloses() {
        #expect(state([hashalom], at(2, "12:00")) == .open(until: "00:15"))
        #expect(state([hashalom], at(6, "10:00")) == .open(until: "16:00"))
    }

    @Test func aSpanPastMidnightIsStillOpenInTheSmallHours() {
        #expect(state([hashalom], at(3, "00:10")) == .open(until: "00:15"))
        #expect(state([hashalom], at(1, "01:00")) == .open(until: "01:30"))
        #expect(state([hashalom], at(3, "00:20")) == .closed(opensAt: .init(day: 3, time: "04:45")))
    }

    @Test func closedOnShabbatUntilSaturdayNight() {
        #expect(state([hashalom], at(7, "12:00")) == .closed(opensAt: .init(day: 7, time: "20:15")))
        #expect(state([hashalom], at(6, "18:00")) == .closed(opensAt: .init(day: 7, time: "20:15")))
    }

    @Test func aroundTheClockClosedAllDayAndTheLatestOfSeveralEntrances() {
        let allDay = entrance(
            [hours([1, 2, 3, 4, 5], nil, nil, allDay: true), hours([6, 7], nil, nil, closed: true)], id: 2)
        #expect(state([allDay], at(1, "03:00")) == .open(until: nil))
        #expect(state([allDay], at(6, "03:00")) == .closed(opensAt: .init(day: 1, time: "00:00")))

        let early = entrance([hours([1, 2, 3, 4, 5], "05:00", "20:00")], id: 3)
        let late = entrance([hours([1, 2, 3, 4, 5], "07:00", "23:00")], id: 4)
        #expect(state([early, late], at(1, "06:00")) == .open(until: "20:00"))
        #expect(state([early, late], at(1, "12:00")) == .open(until: "23:00"))
        #expect(state([early, late], at(1, "22:00")) == .open(until: "23:00"))
        #expect(state([early, late], at(1, "23:30")) == .closed(opensAt: .init(day: 2, time: "05:00")))
    }

    @Test func noEntranceHoursIsUnknown() {
        #expect(state([], at(1, "12:00")) == .unknown)
        #expect(state([entrance([hours([1], "06:00", "22:00", kind: .ticketOffice)])], at(1, "12:00")) == .unknown)
    }

    @Test func aWallClockOnIsraelsClock() {
        // Sunday 13 Sep 2026, 09:05 in Israel
        #expect(WallClock(IsraelTime.date(fromAPI: "2026-09-13T09:05:00")!) == WallClock(day: 1, minutes: 545))
    }

    @Test func daysFoldIntoRanges() {
        let names = ["", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        func label(_ days: [Int]) -> String { StationHoursLogic.dayRangeLabel(days) { names[$0] } }
        #expect(label([1, 2, 3, 4, 5]) == "Sun–Thu")
        #expect(label([6]) == "Fri")
        #expect(label([6, 7]) == "Fri–Sat")
        #expect(label([1, 3, 4, 5, 7]) == "Sun, Tue–Thu, Sat")
        #expect(label([]) == "")
    }

    @Test func theRowsOfOneKindComeInTheOrderOfTheWeek() {
        let rows = StationHoursLogic.hours(
            of: entrance([
                hours([7], "20:15", "01:30"), hours([1, 2, 3, 4, 5], "04:45", "00:15"), hours([6], "04:30", "16:00"),
            ]), kind: .entrance)
        #expect(rows.map { $0.days[0] } == [1, 6, 7])
        #expect(StationHoursLogic.hours(of: hashalom, kind: .ticketOffice).count == 1)
        #expect(StationHoursLogic.hours(of: hashalom, kind: .customerService).isEmpty)
    }

    @Test func entranceBadges() {
        #expect(badge(hashalom, WallClock(day: 2, minutes: 12 * 60)) == .open)
        #expect(badge(hashalom, WallClock(day: 6, minutes: 15 * 60 + 31)) == .closingSoon)
        #expect(badge(hashalom, WallClock(day: 6, minutes: 15 * 60 + 30)) == .closingSoon)
        #expect(badge(hashalom, WallClock(day: 6, minutes: 15 * 60 + 29)) == .open)
        #expect(badge(hashalom, WallClock(day: 2, minutes: 23 * 60 + 50)) == .closingSoon)
        #expect(badge(hashalom, WallClock(day: 3, minutes: 5)) == .closingSoon)
        #expect(badge(hashalom, WallClock(day: 7, minutes: 12 * 60)) == .closed)
        #expect(badge(hashalom, WallClock(day: 6, minutes: 16 * 60)) == .closed)
        #expect(
            badge(entrance([hours([1, 2, 3, 4, 5, 6, 7], nil, nil, allDay: true)]), WallClock(day: 1, minutes: 23 * 60 + 59))
                == .open)
        #expect(badge(entrance([]), WallClock(day: 1, minutes: 600)) == nil)
    }
}

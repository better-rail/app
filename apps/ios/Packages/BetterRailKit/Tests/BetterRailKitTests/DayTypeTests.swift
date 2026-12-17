import Foundation
import Testing

@testable import BetterRailKit

/// The day types of `rail-map-model.test.ts` and `day-type.ts`, and the generated catalogue behind them
struct DayTypeTests {
    private func at(_ wallClock: String) throws -> Date { try #require(IsraelTime.date(fromAPI: wallClock)) }

    @Test(arguments: [
        ("2026-09-09T12:00:00", DayType.weekday),  // Wednesday
        ("2026-09-11T12:00:00", .weekend),  // Friday
        ("2026-09-12T23:00:00", .weekend),  // Saturday night
        ("2026-09-11T01:00:00", .night),  // Thursday night's trains
        ("2026-09-11T04:29:00", .night),
        ("2026-09-11T04:30:00", .weekend),  // Friday's morning service
        ("2026-09-08T04:30:00", .weekday),  // Tuesday's morning service
        ("2026-09-13T01:00:00", .weekend),  // Saturday's last trains
        ("2026-09-12T01:00:00", .weekend),  // Friday night: no trains
    ])
    func theDayTypeFollowsTheIsraeliWeekWithTheServiceDayRollingOverAtThree(wallClock: String, expected: DayType) throws {
        #expect(DayType.current(at: try at(wallClock)) == expected)
    }

    @Test func theDayTypeIsReadOnIsraelsClockWhereverThePhoneIs() throws {
        // 22:30 UTC on a Thursday is 01:30 on Friday in Israel: the night trains
        let date = try #require(try? Date("2026-09-10T22:30:00Z", strategy: .iso8601))
        #expect(DayType.current(at: date) == .night)
    }

    @Test func aLineOrAStationIsShownOnTodaysTimetableOrTheFirstItRunsOn() throws {
        let wednesday = try at("2026-09-09T12:00:00")
        let friday = try at("2026-09-11T12:00:00")
        let thursdayNight = try at("2026-09-11T01:00:00")
        // The Karmiel – Be'er Sheva express doesn't run at the weekend
        #expect(DayType.forLine("3X", at: wednesday) == .weekday)
        #expect(DayType.forLine("3X", at: friday) == .weekday)
        #expect(DayType.forLine("1", at: friday) == .weekend)
        #expect(DayType.forLine("1", at: thursdayNight) == .night)
        #expect(DayType.forLine("2", at: thursdayNight) == .weekday)
        // A line this build doesn't know keeps today's
        #expect(DayType.forLine("99", at: friday) == .weekend)

        // Savidor has night trains; University's only run through it
        #expect(DayType.forStation("3700", at: thursdayNight) == .night)
        #expect(DayType.forStation("3600", at: thursdayNight) == .weekday)
        #expect(DayType.forStation("3600", at: friday) == .weekend)
        #expect(DayType.forStation("1234", at: friday) == .weekend)
    }

    @Test func theCatalogueNamesEveryLineAndKnowsItsStations() throws {
        let stations = try Stations.bundled.get()
        #expect(RailLines.all.count == 14)
        #expect(Set(RailLines.ids).count == RailLines.all.count)
        for line in RailLines.all {
            for language in AppLanguage.allCases { #expect(!line.name(in: language).isEmpty) }
            #expect(line.color.wholeMatch(of: /#[0-9A-Fa-f]{6}/) != nil)
            #expect(line.textColor.wholeMatch(of: /#[0-9A-Fa-f]{6}/) != nil)
            #expect(line.stationIds.count >= 2)
            #expect(line.stationIds.allSatisfy { stations[$0] != nil })
        }
        let nahariyaModiin = try #require(RailLines.line("1"))
        #expect(nahariyaModiin.name(in: .english) == "Nahariya – Modi'in")
        #expect(nahariyaModiin.name(in: .hebrew) == "נהריה – מודיעין")
        #expect(nahariyaModiin.stationIds.first == "1600")
        #expect(RailLines.line("99") == nil)
    }

    @Test func thePatternsOnlyNameLinesAndStationsOfTheCatalogue() {
        for dayType in DayType.allCases {
            let pattern = ServicePatterns.pattern(for: dayType)
            #expect(pattern.lines.allSatisfy { RailLines.line($0) != nil })
            for pair in pattern.irregular + pattern.terminals + pattern.skipped {
                #expect(RailLines.line(pair.lineId)?.calls(at: pair.stationId) == true)
            }
        }
        #expect(ServicePatterns.pattern(for: .night).lines == ["1", "7"])
        #expect(!ServicePatterns.pattern(for: .weekend).lines.contains("3X"))
    }
}

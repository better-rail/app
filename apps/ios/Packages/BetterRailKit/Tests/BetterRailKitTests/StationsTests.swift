import Foundation
import Testing

@testable import BetterRailKit

struct StationsTests {
    @Test(arguments: [
        (AppLanguage.hebrew, "תל אביב - סבידור מרכז"),
        (.english, "Tel Aviv - Savidor Center"),
        (.russian, "Тель-Авив - Мерказ - Центральная"),
        (.arabic, "تل ابيب – ساڤيدور المركز"),
    ])
    func nameFollowsTheLanguage(language: AppLanguage, expected: String) throws {
        let stations = try Stations.bundled.get()
        #expect(stations.name(of: 3700, in: language) == expected)
        #expect(stations["3700"]?.alias == ["ארלוזרוב"])
    }

    @Test func shortNameFallsBackToTheFullName() throws {
        let stations = try Stations.bundled.get()
        #expect(stations["8700"]?.shortName(in: .english) == "Kfar Sava")
        #expect(stations["3700"]?.shortName(in: .english) == "Tel Aviv - Savidor Center")
        let partial = Station(
            id: "1", hebrew: "א", english: "A long name", russian: "Р", arabic: "ع",
            shortName: .init(hebrew: "קצר"), lat: 0, lon: 0
        )
        #expect(partial.shortName(in: .hebrew) == "קצר")
        #expect(partial.shortName(in: .english) == "A long name")
    }

    @Test(arguments: [
        ("he" as String?, AppLanguage.hebrew), ("iw", .hebrew), ("he-IL", .hebrew), ("ar_EG", .arabic), ("ru", .russian),
        ("en-GB", .english), ("fr", .english), (nil, .english),
    ])
    func languageFromLocaleCode(code: String?, expected: AppLanguage) {
        #expect(AppLanguage(languageCode: code) == expected)
    }

    @Test func unknownIdsAreMissingNotFatal() throws {
        let stations = try Stations.bundled.get()
        #expect(stations[99999] == nil)
        #expect(stations.name(of: 99999, in: .hebrew) == nil)
    }

    @Test func headingFollowsTheWholeRun() throws {
        let stations = try Stations.bundled.get()
        // Be'er Sheva → Lod → Tel Aviv → Haifa: north, whatever the stops between
        #expect(stations.heading(ofRun: [7300, 5000, 3700, 2300]) == .north)
        #expect(stations.heading(ofRun: [2300, 3700]) == .south)
        #expect(stations.heading(ofRun: [3700]) == nil)
        #expect(stations.heading(ofRun: [3700, 1]) == nil)
    }

    @Test func unreadableFileIsAnError() {
        #expect(throws: StationsError.self) { try Stations.decode(Data("[]".utf8)) }
    }
}

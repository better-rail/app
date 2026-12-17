import Foundation
import Testing

@testable import BetterRailKit

// Ported from packages/stations/src/search.test.ts, against the generated station list
struct StationSearchTests {
    let stations = try! Stations.current.get().all
    let search = StationSearch.current

    func topResult(_ query: String) -> String? { search.search(query).first?.id }

    @Test func hebrewToQwertyMapsLettersToTheirKeys() {
        #expect(hebrewToQwerty("השלום") == "vakuo")
        #expect(hebrewToQwerty("תל אביב") == ",k tchc")
    }

    @Test func findsStationsTypedWithTheKeyboardLeftOnEnglish() {
        let haifa = search.search("jhpv").prefix(3)
        #expect(haifa.count == 3)
        #expect(haifa.allSatisfy { $0.hebrew.hasPrefix("חיפה") })
        for station in stations {
            #expect(topResult(hebrewToQwerty(station.hebrew)) == station.id, "\(station.english)")
        }
    }

    @Test func findsHebrewAliasesTypedOnAnEnglishKeyboard() {
        #expect(topResult(hebrewToQwerty("ארלוזרוב")) == "3700")
    }

    @Test func stillRanksEnglishNamesFirst() {
        for station in stations {
            #expect(topResult(station.english) == station.id, "\(station.english)")
        }
    }
}

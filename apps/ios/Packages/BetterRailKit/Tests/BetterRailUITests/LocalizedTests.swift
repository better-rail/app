import Foundation
import Testing

@testable import BetterRailUI

/// Lookups against the compiled String Catalog in BetterRailUI's resource bundle.
struct LocalizedTests {
    private func bundle(_ language: String) throws -> Bundle {
        let path = try #require(Bundle.module.path(forResource: language, ofType: "lproj"))
        return try #require(Bundle(path: path))
    }

    @Test func numbersInterpolateAsText() throws {
        #expect(Localized.string("routeDetails.carsCount", 3, bundle: try bundle("en")) == "3 cars")
        // In a right-to-left string Foundation wraps each argument in bidi isolates (FSI … PDI)
        #expect(Localized.string("routeDetails.carsCount", 3, bundle: try bundle("he")) == "\u{2068}3\u{2069} קרונות")
    }

    @Test func argumentsKeepTheEnglishOrder() throws {
        let english = Localized.string("plan.trainFromToStation", 101, "Haifa", "Tel Aviv", bundle: try bundle("en"))
        #expect(english == "Train No. 101 from Haifa to Tel Aviv")
        // A missing argument shows empty rather than crashing
        #expect(Localized.string("common.toStationName", bundle: try bundle("en")) == "to ")
    }

    @Test(arguments: [
        ("en", 1, "For 1 passenger"), ("en", 3, "For 3 passengers"),
        ("he", 1, "עבור נוסע אחד"), ("he", 2, "עבור 2 נוסעים"),
        // 21 is CLDR "one" in Russian, but RN (i18n-js) shows its "other" text
        ("ru", 21, "Пассажиров: 21"),
    ])
    func pluralPicksTheVariation(language: String, count: Int, expected: String) throws {
        #expect(Localized.plural("voucher.forPassengers", count: count, bundle: try bundle(language)) == expected)
    }

    /// The line page's summary card: one train reads in the singular
    @Test(arguments: [
        ("en", 1, "1 train live on this line"), ("en", 12, "12 trains live on this line"),
        ("he", 1, "רכבת אחת נוסעת עכשיו בקו"), ("he", 12, "12 רכבות נוסעות עכשיו בקו"),
        ("ar", 1, "قطار واحد مباشر على الخط"),
        ("ru", 1, "Поездов на линии сейчас: 1"), ("ru", 12, "Поездов на линии сейчас: 12"),
    ])
    func trainsActiveIsAPlural(language: String, count: Int, expected: String) throws {
        #expect(Localized.plural("serviceStatus.trainsActive", count: count, bundle: try bundle(language)) == expected)
    }

    @Test func lookupsFollowAnInAppLanguageSwitch() {
        defer { Localized.language = nil }
        Localized.language = .hebrew
        #expect(Localized.string("plan.title") == "תכנון מסלול")
        Localized.language = .english
        #expect(Localized.string("plan.title") == "Trip Plan")
    }

    @Test func missingTranslationFallsBackToEnglish() throws {
        #expect(Localized.string("common.allow", bundle: try bundle("ar")) == "Allow")
    }
}

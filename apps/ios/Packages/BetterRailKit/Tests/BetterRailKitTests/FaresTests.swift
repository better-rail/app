import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

struct FaresTests {
    private func profile(
        id: Int = 4, name: FareLocalized = FareLocalized(he: "אזרח ותיק"),
        discounts: FarePrices = FarePrices(single: 0.5, daily: 0.5, monthly: 0.5), note: FareLocalized? = nil
    ) -> FareProfile {
        FareProfile(id: id, name: name, discounts: discounts, note: note)
    }

    private let prices = FarePrices(single: 11.5, daily: 23, monthly: 323)

    @Test func legacyGeneralAndMissingCodesMapOntoTheRailAPIsId() {
        #expect(FareLogic.normalizeProfileCode(1) == FareLogic.defaultProfileID)
        #expect(FareLogic.normalizeProfileCode(nil) == FareLogic.defaultProfileID)
        #expect(FareLogic.normalizeProfileCode(0) == 0)
        #expect(FareLogic.normalizeProfileCode(19) == 19)
    }

    @Test func profileNameUsesTheAppLabelElseTheRailAPIsName() {
        #expect(FareLogic.profileName(profile(), language: .english, label: "Senior citizen") == "Senior citizen")
        let unknown = profile(id: 99, name: FareLocalized(he: "פרופיל חדש", en: "New profile"))
        #expect(FareLogic.profileLabelKeys[99] == nil)
        #expect(FareLogic.profileName(unknown, language: .english, label: nil) == "New profile")
        #expect(FareLogic.profileName(unknown, language: .russian, label: nil) == "פרופיל חדש")
    }

    @Test func profileNotePicksTheLanguageFallsBackToHebrewAndDropsTheAsterisk() {
        let withNote = profile(note: FareLocalized(he: "*הנחה בטעינה", en: "*A discount at top-up."))
        #expect(FareLogic.profileNote(withNote, language: .english) == "A discount at top-up.")
        #expect(FareLogic.profileNote(withNote, language: .arabic) == "הנחה בטעינה")
        #expect(FareLogic.profileNote(profile(), language: .english) == nil)
        #expect(FareLogic.profileNote(profile(note: FareLocalized(he: " * ", en: "")), language: .english) == nil)
    }

    @Test func discountsApplyPerProductToTheAgora() {
        #expect(FareLogic.applyDiscount(11.5, rate: 0.5) == 5.75)
        #expect(FareLogic.applyDiscount(323, rate: 0.33) == 216.41)
        #expect(FareLogic.applyDiscount(30.5, rate: 1) == 0)
        #expect(
            FareLogic.discountedPrices(prices, profile: profile())
                == FarePrices(single: 5.75, daily: 11.5, monthly: 161.5))
        #expect(FareLogic.discountedPrices(prices, profile: nil) == prices)
    }

    @Test func freeTravelAndMonthlyOnlyDiscounts() {
        #expect(FareLogic.isFree(1))
        #expect(!FareLogic.isFree(0.5))
        #expect(FareLogic.hasMonthlyOnlyDiscount(profile(discounts: FarePrices(single: 0, daily: 0, monthly: 0.5))))
        #expect(
            !FareLogic.hasMonthlyOnlyDiscount(profile(discounts: FarePrices(single: 0.5, daily: 0.5, monthly: 0.5))))
        #expect(!FareLogic.hasMonthlyOnlyDiscount(profile(discounts: FarePrices(single: 0, daily: 0, monthly: 0))))
        #expect(FareLogic.ridesFree(profile(discounts: FarePrices(single: 1, daily: 1, monthly: 1))))
        #expect(!FareLogic.ridesFree(profile(discounts: FarePrices(single: 1, daily: 1, monthly: 0.5))))
    }

    @Test func aPairWithoutAFareIsNilNotAnError() async throws {
        let transport = FaresTransport(status: 404)
        let api = FaresAPI(client: APIClient(configuration: .production, transport: transport))
        #expect(try await api.getRouteFare(originId: "3700", destinationId: "2300") == nil)
        let url = try #require(transport.urls.withLock { $0.first })
        #expect(url.absoluteString == "https://api.better-rail.co.il/api/v1/fares?from=3700&to=2300")
    }
}

private final class FaresTransport: HTTPTransport {
    let urls = Mutex<[URL]>([])
    let status: Int

    init(status: Int) {
        self.status = status
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        urls.withLock { $0.append(url) }
        return (
            Data(), try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        )
    }
}

import Foundation

/// Fare profiles and discounts (`fare-helpers.ts`).
public enum FareLogic {
    /// Israel Railways' "general" profile. The app used to store 1 for it; see `normalizeProfileCode`.
    public static let defaultProfileID = 0

    /// Maps the legacy stored value for "general" (1, which the rail API doesn't list) onto the real id.
    public static func normalizeProfileCode(_ code: Int?) -> Int {
        guard let code, code != 1 else { return defaultProfileID }
        return code
    }

    /// The app's string key per Israel Railways profile id, so the picker reads in the app's language (the rail API
    /// only publishes Hebrew names). A profile the rail API adds later falls back to the name it sends.
    public static let profileLabelKeys: [Int: String] = [
        0: "profileCodes.general",
        3: "profileCodes.studentExtended",
        4: "profileCodes.seniorCitizen",
        5: "profileCodes.disabled",
        6: "profileCodes.visuallyImpaired",
        19: "profileCodes.studentRegular",
        33: "profileCodes.youth",
        34: "profileCodes.nationalService",
        36: "profileCodes.police",
        37: "profileCodes.prisonService",
        40: "profileCodes.socialSecurity",
        41: "profileCodes.terrorVictims",
        43: "profileCodes.visuallyImpairedEscort",
        45: "profileCodes.zahavKav",
        47: "profileCodes.young",
        48: "profileCodes.peripheryResident",
        49: "profileCodes.dischargedSoldier",
    ]

    /// `label` is the translated `profileLabelKeys` entry; without one, the rail API's name in the language, else Hebrew.
    public static func profileName(_ profile: FareProfile, language: AppLanguage, label: String?) -> String {
        if let label, !label.isEmpty { return label }
        if let name = profile.name[language], !name.isEmpty { return name }
        return profile.name.he
    }

    /// The rail API's footnote for the profile, in the app's language, without its leading asterisk.
    public static func profileNote(_ profile: FareProfile, language: AppLanguage) -> String? {
        guard let note = profile.note else { return nil }
        let text = (note[language] ?? note.he)
            .replacing(/^[\s*]+/, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    public static func isFree(_ rate: Double) -> Bool { rate >= 1 }

    /// Price after a discount rate, to the agora (JS `Math.round`, halves up).
    public static func applyDiscount(_ price: Double, rate: Double) -> Double {
        (price * (1 - rate) * 100 + 0.5).rounded(.down) / 100
    }

    public static func discountedPrices(_ prices: FarePrices, profile: FareProfile?) -> FarePrices {
        guard let profile else { return prices }
        return FarePrices(
            single: applyDiscount(prices.single, rate: profile.discounts.single),
            daily: applyDiscount(prices.daily, rate: profile.discounts.daily),
            monthly: applyDiscount(prices.monthly, rate: profile.discounts.monthly)
        )
    }

    /// Police, discharged soldiers and the like ride free on every ticket, so the picker leaves them out.
    public static func ridesFree(_ profile: FareProfile) -> Bool {
        isFree(profile.discounts.single) && isFree(profile.discounts.daily) && isFree(profile.discounts.monthly)
    }

    /// Discounted on the monthly pass only: a single ride is full price, which surprises riders, so the screen says so.
    public static func hasMonthlyOnlyDiscount(_ profile: FareProfile) -> Bool {
        profile.discounts.single == 0 && profile.discounts.daily == 0 && profile.discounts.monthly > 0
    }

    /// "11.5 ₪", "5.75 ₪", "23 ₪".
    public static func formatPrice(_ price: Double) -> String {
        let amount: String
        if price.rounded() == price, price.isFinite {
            amount = String(Int(price))
        } else {
            let fixed = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), price)
            amount = fixed.hasSuffix("0") ? String(fixed.dropLast()) : fixed
        }
        return "\(amount) ₪"
    }
}

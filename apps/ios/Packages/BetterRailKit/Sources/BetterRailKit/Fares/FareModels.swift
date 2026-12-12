import Foundation

// The server's `/fares` API (`fares-api.types.ts`): a snapshot of Israel Railways' own tariff, served per station pair.

/// A string in the four app languages; the rail API publishes Hebrew, the rest are null.
public struct FareLocalized: Sendable, Codable, Hashable {
    public var he: String
    public var en: String?
    public var ar: String?
    public var ru: String?

    public init(he: String, en: String? = nil, ar: String? = nil, ru: String? = nil) {
        self.he = he
        self.en = en
        self.ar = ar
        self.ru = ru
    }

    public subscript(language: AppLanguage) -> String? {
        switch language {
        case .hebrew: he
        case .english: en
        case .arabic: ar
        case .russian: ru
        }
    }
}

/// Prices in ₪, or (on a profile) the fraction taken off each product (0–1).
public struct FarePrices: Sendable, Codable, Hashable {
    public var single: Double
    public var daily: Double
    public var monthly: Double

    public init(single: Double, daily: Double, monthly: Double) {
        self.single = single
        self.daily = daily
        self.monthly = monthly
    }
}

public struct FareProfile: Sendable, Codable, Hashable, Identifiable {
    public var id: Int
    public var name: FareLocalized
    /// 1 is a free-travel certificate
    public var discounts: FarePrices
    /// The single/daily discount is given as stored value at RavKav top-up, not on the ticket. Absent from older servers.
    public var discountAtTopUp: Bool?
    /// The rail API's footnote for the profile
    public var note: FareLocalized?

    public init(
        id: Int, name: FareLocalized, discounts: FarePrices, discountAtTopUp: Bool? = nil, note: FareLocalized? = nil
    ) {
        self.id = id
        self.name = name
        self.discounts = discounts
        self.discountAtTopUp = discountAtTopUp
        self.note = note
    }
}

public struct FareProfilesResult: Sendable, Codable, Hashable {
    public var updatedAt: String
    public var profiles: [FareProfile]
}

public struct RouteFare: Sendable, Codable, Hashable {
    public var from: Int
    public var to: Int
    /// Israel Railways' distance ring, 1–5
    public var distanceCode: Int
    /// Full (undiscounted) prices
    public var prices: FarePrices
    public var updatedAt: String

    public init(from: Int, to: Int, distanceCode: Int, prices: FarePrices, updatedAt: String) {
        self.from = from
        self.to = to
        self.distanceCode = distanceCode
        self.prices = prices
        self.updatedAt = updatedAt
    }
}

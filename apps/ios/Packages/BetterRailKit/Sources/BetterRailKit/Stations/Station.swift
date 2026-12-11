import Foundation

/// The app's languages (`i18n.ts`).
public enum AppLanguage: String, Sendable, Codable, CaseIterable, Hashable {
    case hebrew = "he"
    case english = "en"
    case arabic = "ar"
    case russian = "ru"

    /// The language for a locale or language code ("he-IL", "iw" is legacy Hebrew); anything else is English, as in
    /// `getInitialLanguage`.
    public init(languageCode: String?) {
        switch languageCode?.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first {
        case "he", "iw": self = .hebrew
        case "ar": self = .arabic
        case "ru": self = .russian
        default: self = .english
        }
    }

    public init(locale: Locale) {
        self.init(languageCode: locale.language.languageCode?.identifier)
    }

    /// The rail API's `LanguageId` (`railApiLocales`).
    public var railAPIName: String {
        switch self {
        case .hebrew: "Hebrew"
        case .english: "English"
        case .arabic: "Arabic"
        case .russian: "Russian"
        }
    }

    public var isRightToLeft: Bool { self == .hebrew || self == .arabic }
}

/// A station from `packages/stations` (generated into the kit's `stations.json`).
public struct Station: Sendable, Codable, Hashable, Identifiable {
    /// Compact names for tight spaces; a missing locale keeps the full name.
    public struct ShortNames: Sendable, Codable, Hashable {
        public var hebrew: String?
        public var english: String?
        public var russian: String?
        public var arabic: String?

        public init(hebrew: String? = nil, english: String? = nil, russian: String? = nil, arabic: String? = nil) {
            self.hebrew = hebrew
            self.english = english
            self.russian = russian
            self.arabic = arabic
        }
    }

    /// Israel Railways station id, e.g. "3700"
    public var id: String
    public var hebrew: String
    public var english: String
    public var russian: String
    public var arabic: String
    public var shortName: ShortNames?
    /// Photo key: the file name under `packages/stations/images` without its extension
    public var image: String?
    /// Other names riders search for
    public var alias: [String]
    public var lat: Double
    public var lon: Double

    public init(
        id: String, hebrew: String, english: String, russian: String, arabic: String, shortName: ShortNames? = nil,
        image: String? = nil, alias: [String] = [], lat: Double, lon: Double
    ) {
        self.id = id
        self.hebrew = hebrew
        self.english = english
        self.russian = russian
        self.arabic = arabic
        self.shortName = shortName
        self.image = image
        self.alias = alias
        self.lat = lat
        self.lon = lon
    }

    public func name(in language: AppLanguage) -> String {
        switch language {
        case .hebrew: hebrew
        case .english: english
        case .arabic: arabic
        case .russian: russian
        }
    }

    public func shortName(in language: AppLanguage) -> String {
        let short: String? =
            switch language {
            case .hebrew: shortName?.hebrew
            case .english: shortName?.english
            case .arabic: shortName?.arabic
            case .russian: shortName?.russian
            }
        return short ?? name(in: language)
    }
}

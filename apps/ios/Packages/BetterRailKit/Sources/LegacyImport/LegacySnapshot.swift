import BetterRailKit
import Foundation

/// The stores the import tracks one by one (the per-store ledger's keys)
public enum LegacyStore: String, Sendable, CaseIterable, Hashable {
    case routePlan, recentSearches, favorites, settings, ride, user, vouchers, recurringRides, appFlags, language, posthog
}

/// Everything read from the RN app, one outcome per store.
public struct LegacySnapshot: Sendable, Equatable {
    public var routePlan: LegacyRead<LegacyRoutePlan>
    public var recentSearches: LegacyRead<[LegacyRecentSearch]>
    public var favorites: LegacyRead<[LegacyFavoriteRoute]>
    public var settings: LegacyRead<LegacySettings>
    public var ride: LegacyRead<LegacyRide>
    public var user: LegacyRead<LegacyUser>
    /// Already pruned a day past arrival; merge with `VouchersState.merging(_:at:)`
    public var vouchers: LegacyRead<VouchersState>
    public var recurringRides: LegacyRead<RecurringRidesState>
    public var appFlags: LegacyRead<LegacyAppFlags>
    public var language: LegacyRead<AppLanguage>
    public var posthog: LegacyRead<LegacyPostHogIdentity>

    /// Every store with the same outcome, for a source that couldn't be read as a whole
    static func all(_ status: LegacyReadStatus, reason: String = "") -> LegacySnapshot {
        func make<T>() -> LegacyRead<T> {
            switch status {
            case .absent, .present: .absent
            case .unreadable: .unreadable(reason: reason)
            case .locked: .locked
            }
        }
        return LegacySnapshot(
            routePlan: make(), recentSearches: make(), favorites: make(), settings: make(), ride: make(), user: make(),
            vouchers: make(), recurringRides: make(), appFlags: make(), language: make(), posthog: make()
        )
    }

    public func status(of store: LegacyStore) -> LegacyReadStatus {
        switch store {
        case .routePlan: routePlan.status
        case .recentSearches: recentSearches.status
        case .favorites: favorites.status
        case .settings: settings.status
        case .ride: ride.status
        case .user: user.status
        case .vouchers: vouchers.status
        case .recurringRides: recurringRides.status
        case .appFlags: appFlags.status
        case .language: language.status
        case .posthog: posthog.status
        }
    }
}

/// The planner's last origin and destination (`route-plan.ts`; the date and date type always start fresh)
public struct LegacyRoutePlan: Sendable, Hashable {
    public var originId: Int?
    public var destinationId: Int?
}

/// A station the rider searched for (`recent-searches.ts`)
public struct LegacyRecentSearch: Sendable, Hashable {
    public var stationId: Int
    public var updatedAt: Date
}

/// A saved route (`FavoriteRoute` in `favorites.ts`). `id` is what quick actions (`favorite-<id>`) and the watch's
/// `favoritesOrder` refer to.
public struct LegacyFavoriteRoute: Sendable, Hashable {
    public var id: String
    public var originId: Int
    public var destinationId: Int
    public var label: String?
}

public enum LegacyColorScheme: String, Sendable, Hashable {
    case automatic, light, dark
}

/// `SettingsState` after `hydrateSettingsStore`
public struct LegacySettings: Sendable, Hashable {
    public var seenUrgentMessagesIds: [Int] = []
    /// The Israel Railways fare profile (0 = general)
    public var profileCode = 0
    public var tips = TipLedger()
    public var showRouteCardHeader = false
    public var showHourIndex = false
    public var colorScheme = LegacyColorScheme.automatic
    public var accentTheme = AccentTheme.default
    public var showThemeBackground = false
    public var useAlternateTimeFont = false
    public var hideSlowTrains = false
    /// nil = no limit, 0 = direct only, 1 = up to one change
    public var maxChanges: Int?
    public var trainSearchCount = 0
    public var seenTrainInfoPrompt = false
    public var arrivalAlarmSound = ArrivalAlarmSound.default
    /// The stations the rider is pushed about; the old per-station list (`stationsNotifications`) reads as every line
    public var stationAlerts: [StationAlert] = []
    /// The push token the server holds them under: nil for none, "" when an older build kept only that it registered
    public var stationAlertsToken: String?
}

/// The live ride and its arrival alarm (`ride.ts`). Fire dates and route times are instants. The system alarm ids come
/// from `arrival-alarm.json`, merged by `rideId` / `alarmId`.
public struct LegacyRide: Sendable, Hashable {
    /// `id`, `route`, the alarm, the chosen and rung stops, and `pendingArrivalAlarmRemoval`
    public var state: ArrivalAlarmRideState
    public var rideCount: Int
}

/// `UserState`
public struct LegacyUser: Sendable, Hashable {
    /// nil until the rider chose in Privacy
    public var disableTelemetry: Bool?
}

/// Loose AsyncStorage keys the app keeps as bookkeeping.
public struct LegacyAppFlags: Sendable, Hashable {
    /// `telemetry_disabled`, kept alongside `user.disableTelemetry`
    public var telemetryDisabled: Bool?
    public var appInstallDate: Date?
    public var lastInAppReview: Date?
    /// The SHA-256 of the state the server last accepted
    public var deviceLastSync: String?
    public var posthogUserProperties: [String: String]?
    public var posthogUserPropertiesSent: [String: String]?
    public var seenLiveAnnouncement: Date?
}

/// posthog-react-native's persisted identity (`.posthog-rn.json`)
public struct LegacyPostHogIdentity: Sendable, Hashable {
    /// `distinct_id`, or `anonymous_id` before the first identify
    public var distinctId: String?
    public var optedOut: Bool
}

/// The language-related standard defaults the RN app kept (`i18n.ts`)
public struct LegacyDefaults: Sendable, Hashable {
    public var appleLanguages: [String]?
    /// The language the app last wrote to `AppleLanguages`, to tell apart a change made in iOS Settings
    public var syncedAppleLanguage: String?

    public init(appleLanguages: [String]? = nil, syncedAppleLanguage: String? = nil) {
        self.appleLanguages = appleLanguages
        self.syncedAppleLanguage = syncedAppleLanguage
    }

    public static func standard() -> LegacyDefaults {
        let defaults = UserDefaults.standard
        return LegacyDefaults(
            appleLanguages: defaults.stringArray(forKey: "AppleLanguages"),
            syncedAppleLanguage: defaults.string(forKey: "syncedAppleLanguage")
        )
    }
}

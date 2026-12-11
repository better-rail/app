import Foundation
import Observation

/// The public accent themes (`accent-themes.ts`; `AccentThemes.ids` in `BetterRailUI`). Any other id, like RN's hidden
/// themes, reads as `default`.
public enum AccentTheme: String, CaseIterable, Sendable, Codable {
    case `default`, telAviv, jerusalem, haifa
}

public enum ColorSchemePreference: String, CaseIterable, Sendable, Codable {
    case automatic, light, dark
}

/// RN's `SettingsState` (`models/settings/settings.ts`), with its defaults
public struct AppSettings: Sendable, Hashable {
    public var seenUrgentMessagesIds: [Int] = []
    /// Israel Railways' fare profile id; 0 is "general"
    public var profileCode = 0
    public var tips = TipLedger()
    public var showRouteCardHeader = false
    public var showHourIndex = false
    public var colorScheme = ColorSchemePreference.automatic
    public var accentTheme = AccentTheme.default
    public var showThemeBackground = false
    public var useAlternateTimeFont = false
    public var hideSlowTrains = false
    /// nil: no limit, 0: direct only, 1: up to one change
    public var maxChanges: Int?
    public var trainSearchCount = 0
    public var seenTrainInfoPrompt = false
    /// An `ArrivalAlarmSound` id
    public var arrivalAlarmSound = ArrivalAlarmSound.default.rawValue

    public init() {}

    /// Searches counted toward the train info prompt (`TRAIN_INFO_PROMPT_SEARCH_THRESHOLD`)
    public static let trainInfoPromptSearchThreshold = 2
}

/// The last origin and destination picked in the planner (`routePlan`). The date always starts fresh.
public struct RoutePlan: Sendable, Hashable {
    public var originId: String?
    public var destinationId: String?

    public init(originId: String? = nil, destinationId: String? = nil) {
        self.originId = originId
        self.destinationId = destinationId
    }
}

/// RN's loose AsyncStorage flags and the telemetry choice (`root.user`, `telemetry_disabled`)
public struct AppFlags: Sendable, Hashable {
    public var appInstallDate: Date?
    public var lastInAppReview: Date?
    /// nil until the rider chooses
    public var disableTelemetry: Bool?

    public init(appInstallDate: Date? = nil, lastInAppReview: Date? = nil, disableTelemetry: Bool? = nil) {
        self.appInstallDate = appInstallDate
        self.lastInAppReview = lastInAppReview
        self.disableTelemetry = disableTelemetry
    }
}

/// Settings, the route plan and app flags in the App Group's defaults, one key per value under RN's names, plus the
/// app language in the standard defaults. Every change is written at once.
@MainActor
@Observable
public final class SettingsStore: TipLedgerStore {
    public enum Key {
        public static let seenUrgentMessagesIds = "seenUrgentMessagesIds"
        public static let profileCode = "profileCode"
        public static let totalTip = "totalTip"
        public static let recordedTipTransactionIds = "recordedTipTransactionIds"
        public static let showRouteCardHeader = "showRouteCardHeader"
        public static let showHourIndex = "showHourIndex"
        public static let colorScheme = "colorScheme"
        public static let accentTheme = "accentTheme"
        public static let showThemeBackground = "showThemeBackground"
        public static let useAlternateTimeFont = "useAlternateTimeFont"
        public static let hideSlowTrains = "hideSlowTrains"
        public static let maxChanges = "maxChanges"
        public static let trainSearchCount = "trainSearchCount"
        public static let seenTrainInfoPrompt = "seenTrainInfoPrompt"
        public static let arrivalAlarmSound = "arrivalAlarmSound"
        public static let routePlanOrigin = "routePlanOrigin"
        public static let routePlanDestination = "routePlanDestination"
        /// `[originId, destinationId]` as strings, read by the `StationIntent` extension (`saveCurrentRoute`)
        public static let defaultRoute = "defaultRoute"
        public static let appInstallDate = "appInstallDate"
        public static let lastInAppReview = "lastInAppReview"
        public static let disableTelemetry = "disableTelemetry"
        /// The groups the rider changed natively, so a legacy import merges instead of replacing them
        public static let nativeEdited = "nativeEditedSettings"
        /// Standard defaults: the app's iOS language, and the one the app last wrote there (`i18n.ts`)
        public static let appleLanguages = "AppleLanguages"
        public static let syncedAppleLanguage = "syncedAppleLanguage"

        static let settings: [String] = [
            seenUrgentMessagesIds, profileCode, totalTip, recordedTipTransactionIds, showRouteCardHeader, showHourIndex,
            colorScheme, accentTheme, showThemeBackground, useAlternateTimeFont, hideSlowTrains, maxChanges,
            trainSearchCount, seenTrainInfoPrompt, arrivalAlarmSound,
        ]
    }

    /// What a legacy import tracks native edits by
    enum Group: String { case settings, routePlan, language }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let standardDefaults: UserDefaults
    @ObservationIgnored private var importsClosed = false

    public private(set) var settings: AppSettings
    public private(set) var routePlan: RoutePlan
    public private(set) var flags: AppFlags
    public private(set) var language: AppLanguage

    /// - Parameters:
    ///   - defaults: the App Group's suite (`AppGroup.defaults`)
    ///   - standardDefaults: where iOS keeps the app's language
    public init(defaults: UserDefaults, standardDefaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.standardDefaults = standardDefaults
        settings = Self.readSettings(defaults)
        routePlan = RoutePlan(
            originId: defaults.string(forKey: Key.routePlanOrigin),
            destinationId: defaults.string(forKey: Key.routePlanDestination))
        flags = AppFlags(
            appInstallDate: defaults.object(forKey: Key.appInstallDate) as? Date,
            lastInAppReview: defaults.object(forKey: Key.lastInAppReview) as? Date,
            disableTelemetry: defaults.object(forKey: Key.disableTelemetry) as? Bool)
        language = AppLanguage(languageCode: Self.appleLanguage(standardDefaults))
    }

    public static func appGroup() -> SettingsStore? {
        AppGroup.defaults.map { SettingsStore(defaults: $0) }
    }

    // MARK: Settings

    /// Changes settings and writes the keys that changed
    public func update(_ body: (inout AppSettings) -> Void) {
        var next = settings
        body(&next)
        guard next != settings else { return }
        write(next)
        markEdited(.settings)
    }

    /// Counts a search toward the train info prompt, up to the threshold (`recordTrainSearch`)
    public func recordTrainSearch() {
        guard settings.trainSearchCount < AppSettings.trainInfoPromptSearchThreshold else { return }
        update { $0.trainSearchCount += 1 }
    }

    // MARK: Tips

    public func hasRecordedTip(_ transactionId: String) -> Bool { settings.tips.hasRecordedTip(transactionId) }

    public func recordTip(_ transactionId: String, amount: Double) {
        update { $0.tips.recordTip(transactionId, amount: amount) }
    }

    /// Both tip keys are already written together by `recordTip`
    public func persist() async throws {}

    // MARK: Route plan

    /// Saves the planner's stations. With both set, also writes `defaultRoute` for the Siri intent, as RN does.
    public func setRoutePlan(_ plan: RoutePlan) {
        guard plan != routePlan else { return }
        writeRoutePlan(plan)
        markEdited(.routePlan)
    }

    public func switchDirection() {
        setRoutePlan(RoutePlan(originId: routePlan.destinationId, destinationId: routePlan.originId))
    }

    // MARK: Flags

    /// Records the first launch's date once (`planner-screen-header.tsx`)
    public func recordAppInstallIfNeeded(now: Date = Date()) {
        guard flags.appInstallDate == nil else { return }
        flags.appInstallDate = now
        defaults.set(now, forKey: Key.appInstallDate)
    }

    public func setLastInAppReview(_ date: Date) {
        flags.lastInAppReview = date
        defaults.set(date, forKey: Key.lastInAppReview)
    }

    public func setDisableTelemetry(_ disabled: Bool) {
        flags.disableTelemetry = disabled
        defaults.set(disabled, forKey: Key.disableTelemetry)
    }

    // MARK: Language

    /// Makes `language` the app's iOS language from the next launch, and marks it as the app's own choice
    public func setLanguage(_ language: AppLanguage) {
        writeLanguage(language)
        markEdited(.language)
    }

    /// The language picked in iOS Settings → Better Rail → Language since the app last wrote it, if any
    /// (`getLanguageChangedInIOSSettings`)
    public var languageChangedInIOSSettings: AppLanguage? {
        guard let synced = standardDefaults.string(forKey: Key.syncedAppleLanguage),
            let code = Self.appleLanguage(standardDefaults)?.split(separator: "-").first.map(String.init),
            code != synced, let language = AppLanguage(rawValue: code)
        else { return nil }
        return language
    }

    // MARK: Legacy import

    /// RN's `root.settings`, already through `hydrateSettingsStore`'s rules. After a native change the rider's
    /// settings stay; counters and the tip ledger are combined, so nothing counted is lost or counted twice.
    @discardableResult
    public func importLegacy(settings imported: AppSettings) throws -> ImportOutcome {
        guard !importsClosed else { throw StoreError.importClosed }
        guard isEdited(.settings) else {
            write(imported)
            return .imported
        }
        var merged = settings
        merged.tips = settings.tips.merging(imported.tips)
        merged.trainSearchCount = max(settings.trainSearchCount, imported.trainSearchCount)
        merged.seenTrainInfoPrompt = settings.seenTrainInfoPrompt || imported.seenTrainInfoPrompt
        merged.seenUrgentMessagesIds += imported.seenUrgentMessagesIds.filter {
            !settings.seenUrgentMessagesIds.contains($0)
        }
        guard merged != settings else { return .keptNative }
        write(merged)
        return .merged
    }

    /// RN's `root.routePlan` (station ids)
    @discardableResult
    public func importLegacy(routePlan imported: RoutePlan) throws -> ImportOutcome {
        guard !importsClosed else { throw StoreError.importClosed }
        guard !isEdited(.routePlan) else { return .keptNative }
        writeRoutePlan(imported)
        return .imported
    }

    /// RN's loose flags. The earlier install date and the later review win; a telemetry choice made natively stays.
    @discardableResult
    public func importLegacy(flags imported: AppFlags) throws -> ImportOutcome {
        guard !importsClosed else { throw StoreError.importClosed }
        var merged = flags
        merged.appInstallDate = [flags.appInstallDate, imported.appInstallDate].compactMap(\.self).min()
        merged.lastInAppReview = [flags.lastInAppReview, imported.lastInAppReview].compactMap(\.self).max()
        merged.disableTelemetry = flags.disableTelemetry ?? imported.disableTelemetry
        guard merged != flags else { return .keptNative }
        if let date = merged.appInstallDate { defaults.set(date, forKey: Key.appInstallDate) }
        if let date = merged.lastInAppReview { defaults.set(date, forKey: Key.lastInAppReview) }
        if let disabled = merged.disableTelemetry { defaults.set(disabled, forKey: Key.disableTelemetry) }
        flags = merged
        return .imported
    }

    /// RN's `appLanguage`. As at RN's launch (`_layout.tsx`), a language picked in iOS Settings wins over it.
    @discardableResult
    public func importLegacy(appLanguage imported: AppLanguage?) throws -> ImportOutcome {
        guard !importsClosed else { throw StoreError.importClosed }
        guard !isEdited(.language) else { return .keptNative }
        guard let chosen = languageChangedInIOSSettings ?? imported else { return .keptNative }
        writeLanguage(chosen)
        return .imported
    }

    // MARK: Reset

    /// "Delete all data": settings, the route plan (and `defaultRoute`) and the flags go; the telemetry choice and the
    /// language stay. Imports are refused from then on in this process.
    public func reset() {
        importsClosed = true
        write(AppSettings())
        writeRoutePlan(RoutePlan())
        defaults.removeObject(forKey: Key.defaultRoute)
        defaults.removeObject(forKey: Key.appInstallDate)
        defaults.removeObject(forKey: Key.lastInAppReview)
        flags.appInstallDate = nil
        flags.lastInAppReview = nil
        defaults.removeObject(forKey: Key.nativeEdited)
    }

    // MARK: Storage

    func isEdited(_ group: Group) -> Bool {
        defaults.stringArray(forKey: Key.nativeEdited)?.contains(group.rawValue) ?? false
    }

    private func markEdited(_ group: Group) {
        let edited = defaults.stringArray(forKey: Key.nativeEdited) ?? []
        guard !edited.contains(group.rawValue) else { return }
        defaults.set(edited + [group.rawValue], forKey: Key.nativeEdited)
    }

    private func write(_ next: AppSettings) {
        let old = Self.plist(settings)
        for (key, value) in Self.plist(next) where !Self.isEqual(old[key] ?? nil, value) {
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
        settings = next
    }

    private func writeRoutePlan(_ plan: RoutePlan) {
        for (key, value) in [(Key.routePlanOrigin, plan.originId), (Key.routePlanDestination, plan.destinationId)] {
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
        // RN writes it only with both stations, and never clears it
        if let origin = plan.originId, let destination = plan.destinationId, !origin.isEmpty, !destination.isEmpty {
            defaults.set([origin, destination], forKey: Key.defaultRoute)
        }
        routePlan = plan
    }

    private func writeLanguage(_ language: AppLanguage) {
        standardDefaults.set([language.rawValue], forKey: Key.appleLanguages)
        standardDefaults.set(language.rawValue, forKey: Key.syncedAppleLanguage)
        self.language = language
    }

    private static func appleLanguage(_ defaults: UserDefaults) -> String? {
        defaults.stringArray(forKey: Key.appleLanguages)?.first
    }

    private static func plist(_ settings: AppSettings) -> [String: Any?] {
        [
            Key.seenUrgentMessagesIds: settings.seenUrgentMessagesIds,
            Key.profileCode: settings.profileCode,
            Key.totalTip: settings.tips.totalTip,
            Key.recordedTipTransactionIds: settings.tips.recordedTipTransactionIds,
            Key.showRouteCardHeader: settings.showRouteCardHeader,
            Key.showHourIndex: settings.showHourIndex,
            Key.colorScheme: settings.colorScheme.rawValue,
            Key.accentTheme: settings.accentTheme.rawValue,
            Key.showThemeBackground: settings.showThemeBackground,
            Key.useAlternateTimeFont: settings.useAlternateTimeFont,
            Key.hideSlowTrains: settings.hideSlowTrains,
            Key.maxChanges: settings.maxChanges,
            Key.trainSearchCount: settings.trainSearchCount,
            Key.seenTrainInfoPrompt: settings.seenTrainInfoPrompt,
            Key.arrivalAlarmSound: settings.arrivalAlarmSound,
        ]
    }

    private static func isEqual(_ lhs: Any?, _ rhs: Any?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): true
        case (let lhs?, let rhs?): (lhs as AnyObject as? NSObject)?.isEqual(rhs) ?? false
        default: false
        }
    }

    private static func readSettings(_ defaults: UserDefaults) -> AppSettings {
        var settings = AppSettings()
        let stored = defaults.dictionaryRepresentation()
        func value<T>(_ key: String, _: T.Type = T.self) -> T? { stored[key] as? T }

        settings.seenUrgentMessagesIds = value(Key.seenUrgentMessagesIds) ?? []
        settings.profileCode = value(Key.profileCode) ?? 0
        settings.tips = TipLedger(
            totalTip: value(Key.totalTip) ?? 0, recordedTipTransactionIds: value(Key.recordedTipTransactionIds) ?? [])
        settings.showRouteCardHeader = value(Key.showRouteCardHeader) ?? false
        settings.showHourIndex = value(Key.showHourIndex) ?? false
        settings.colorScheme = value(Key.colorScheme, String.self).flatMap(ColorSchemePreference.init) ?? .automatic
        settings.accentTheme = value(Key.accentTheme, String.self).flatMap(AccentTheme.init) ?? .default
        settings.showThemeBackground = value(Key.showThemeBackground) ?? false
        settings.useAlternateTimeFont = value(Key.useAlternateTimeFont) ?? false
        settings.hideSlowTrains = value(Key.hideSlowTrains) ?? false
        settings.maxChanges = value(Key.maxChanges, Int.self).flatMap { [0, 1].contains($0) ? $0 : nil }
        settings.trainSearchCount = min(
            max(value(Key.trainSearchCount) ?? 0, 0), AppSettings.trainInfoPromptSearchThreshold)
        settings.seenTrainInfoPrompt = value(Key.seenTrainInfoPrompt) ?? false
        settings.arrivalAlarmSound =
            value(Key.arrivalAlarmSound, String.self).flatMap(ArrivalAlarmSound.init)?.rawValue
            ?? ArrivalAlarmSound.default.rawValue
        return settings
    }
}

extension TipLedger {
    /// Both ledgers' tips, each counted once. Overlapping ids mean the same tips were counted on both sides, so the
    /// larger total stands rather than counting them twice.
    public func merging(_ other: TipLedger) -> TipLedger {
        let known = Set(recordedTipTransactionIds)
        let added = other.recordedTipTransactionIds.filter { !known.contains($0) }
        let overlaps = added.count < other.recordedTipTransactionIds.count
        return TipLedger(
            totalTip: overlaps ? max(totalTip, other.totalTip) : totalTip + other.totalTip,
            recordedTipTransactionIds: recordedTipTransactionIds + added)
    }
}

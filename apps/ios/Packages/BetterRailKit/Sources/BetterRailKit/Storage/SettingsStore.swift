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
    /// The stations the rider wants pushes about, in the order they were added. Change them with the list's own
    /// `follow`, `setLines`, `setDays` and `unfollow`.
    public var stationAlerts: [StationAlert] = []
    /// The push token the server holds this device's station alerts under (nil: none), so an emptied list, a revoked
    /// permission or a new token can still be told to it. "" is a subscription an older RN build made without keeping
    /// its token: the current one is assumed. Bookkeeping, set through `SettingsStore.setStationAlertsToken`.
    public var stationAlertsToken: String?
    /// The app a bus line or stop opens in; nil asks each time, and the rider's pick is then kept. Native only.
    public var busTransitApp: TransitApp?
    /// The announced changes the list of them has shown (`UnreadUpdates`), by id. Bookkeeping, set through
    /// `SettingsStore.markServiceUpdatesSeen`. Native only.
    public var seenServiceUpdateIds: [String] = []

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

/// The tip ledger's file (`tips.json`): RN's ledger as imported, and every tip counted here with its amount, so a
/// retried import replaces the baseline instead of adding it again.
public struct StoredTips: Codable, Sendable, Hashable {
    public struct Tip: Codable, Sendable, Hashable {
        public var transactionId: String
        public var amount: Double

        public init(transactionId: String, amount: Double) {
            self.transactionId = transactionId
            self.amount = amount
        }
    }

    public var legacy: TipLedger?
    public var native: [Tip]

    public init(legacy: TipLedger? = nil, native: [Tip] = []) {
        self.legacy = legacy
        self.native = native
    }

    /// RN's tips, then each native one RN didn't already count
    public var ledger: TipLedger {
        let legacyIds = Set(legacy?.recordedTipTransactionIds ?? [])
        let added = native.filter { !legacyIds.contains($0.transactionId) }
        return TipLedger(
            totalTip: (legacy?.totalTip ?? 0) + added.reduce(0) { $0 + $1.amount },
            recordedTipTransactionIds: (legacy?.recordedTipTransactionIds ?? []) + added.map(\.transactionId))
    }
}

/// Settings, the route plan and app flags in the App Group's defaults, one key per value under RN's names, plus the
/// app language in the standard defaults. The tip ledger is its own file, so a tip is durable before it's finished.
///
/// Nothing is read or written until `load()` finds protected data available: before the first unlock the defaults read
/// as empty, and caching that would pass the defaults off as the rider's settings.
@MainActor
@Observable
public final class SettingsStore: TipLedgerStore {
    public enum Key {
        public static let seenUrgentMessagesIds = "seenUrgentMessagesIds"
        public static let profileCode = "profileCode"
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
        /// A list of `{stationId, lineIds?, dayTypes?}`; a missing choice is "every one"
        public static let stationAlerts = "stationAlerts"
        public static let stationAlertsToken = "stationAlertsToken"
        public static let busTransitApp = "busTransitApp"
        public static let seenServiceUpdateIds = "seenServiceUpdateIds"
        public static let routePlanOrigin = "routePlanOrigin"
        public static let routePlanDestination = "routePlanDestination"
        /// `[originId, destinationId]` as strings, a new widget's route (RN's `saveCurrentRoute`)
        public static let defaultRoute = "defaultRoute"
        public static let appInstallDate = "appInstallDate"
        public static let lastInAppReview = "lastInAppReview"
        public static let disableTelemetry = "disableTelemetry"
        /// The preferences (by key, plus `routePlan` and `language`) the rider changed natively, which an import keeps
        public static let nativeEdited = "nativeEditedSettings"
        /// Standard defaults: the app's iOS language, and the one the app last wrote there (`i18n.ts`)
        public static let appleLanguages = "AppleLanguages"
        public static let syncedAppleLanguage = "syncedAppleLanguage"
    }

    public enum Status: Sendable, Equatable {
        case notLoaded
        case ready
        /// Protected data isn't available yet (before the first unlock): `load()` again later
        case unavailable
    }

    public static let tipsFileName = "tips.json"
    /// Created on every load: creating a protected file fails before the first unlock, even where reading wouldn't
    static let probeName = ".settings-probe"

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let standardDefaults: UserDefaults
    @ObservationIgnored private let directory: URL?
    @ObservationIgnored public let tips: FileBackedStore<StoredTips>
    @ObservationIgnored private var importsClosed = false
    /// Set by `preload()` or `load()`; writes that touch only the defaults need just this, not the tips
    @ObservationIgnored private var defaultsRead = false

    public private(set) var status = Status.notLoaded
    /// The settings without tips, which live in `tips`
    private var stored = AppSettings()
    public private(set) var routePlan = RoutePlan()
    public private(set) var flags = AppFlags()
    public private(set) var language = AppLanguage.english

    /// - Parameters:
    ///   - defaults: the App Group's suite (`AppGroup.defaults`)
    ///   - standardDefaults: where iOS keeps the app's language
    ///   - directory: where `tips.json` lives (the App Group container)
    public init(defaults: UserDefaults, standardDefaults: UserDefaults = .standard, directory: URL?) {
        self.defaults = defaults
        self.standardDefaults = standardDefaults
        self.directory = directory
        tips = FileBackedStore(
            file: VersionedFile(directory: directory, name: Self.tipsFileName, schema: StoreSchema(version: 1)),
            initial: StoredTips())
    }

    public static func appGroup() -> SettingsStore? {
        AppGroup.defaults.map { SettingsStore(defaults: $0, directory: AppGroup.containerURL) }
    }

    /// The settings, with the tip ledger from `tips.json`
    public var settings: AppSettings {
        var settings = stored
        settings.tips = tips.value.ledger
        return settings
    }

    /// Reads the defaults and the tips once protected data is available. Call again after `.unavailable`.
    public func load() async {
        guard status != .ready else { return }
        guard Self.protectedDataAvailable(in: directory) else {
            status = .unavailable
            return
        }
        await tips.load()
        guard status != .ready else { return }
        readDefaults()
        status = .ready
    }

    /// Reads the defaults synchronously, so the first frame shows the saved stations and preferences. Writes to the
    /// defaults work from here; the tips, imports and reset wait for `load()`.
    public func preload() {
        guard status == .notLoaded, Self.protectedDataAvailable(in: directory) else { return }
        readDefaults()
    }

    private func readDefaults() {
        stored = Self.readSettings(defaults)
        routePlan = RoutePlan(
            originId: defaults.string(forKey: Key.routePlanOrigin),
            destinationId: defaults.string(forKey: Key.routePlanDestination))
        flags = AppFlags(
            appInstallDate: defaults.object(forKey: Key.appInstallDate) as? Date,
            lastInAppReview: defaults.object(forKey: Key.lastInAppReview) as? Date,
            disableTelemetry: defaults.object(forKey: Key.disableTelemetry) as? Bool)
        language = AppLanguage(languageCode: Self.appleLanguage(standardDefaults))
        defaultsRead = true
    }

    // MARK: Settings

    /// Changes settings and writes the keys that changed. Tips change only through `recordTip`.
    public func update(_ body: (inout AppSettings) -> Void) throws {
        try requireDefaults()
        var next = stored
        body(&next)
        markEdited(write(next))
    }

    /// Counts a search toward the train info prompt, up to the threshold (`recordTrainSearch`)
    public func recordTrainSearch() throws {
        guard stored.trainSearchCount < AppSettings.trainInfoPromptSearchThreshold else { return }
        try update { $0.trainSearchCount += 1 }
    }

    /// Records the token the server holds the station alerts under (`setStationAlertsToken`). The sync's own
    /// bookkeeping, not a change of the rider's: an import still brings RN's alerts.
    public func setStationAlertsToken(_ token: String?) throws {
        try requireDefaults()
        var next = stored
        next.stationAlertsToken = token
        write(next)
    }

    /// Records that the list of announced changes has shown these. Bookkeeping, as the token above.
    public func markServiceUpdatesSeen(_ ids: [String]) throws {
        try requireDefaults()
        var next = stored
        next.seenServiceUpdateIds = UnreadUpdates.seen(stored.seenServiceUpdateIds, showing: ids)
        guard next != stored else { return }
        write(next)
    }

    // MARK: Tips

    public func hasRecordedTip(_ transactionId: String) -> Bool { settings.tips.hasRecordedTip(transactionId) }

    /// Counts the tip in memory; `persist()` makes it durable. Before the tips are loaded nothing is counted and
    /// `persist()` throws, so the transaction stays unfinished.
    public func recordTip(_ transactionId: String, amount: Double) {
        guard status == .ready, !hasRecordedTip(transactionId) else { return }
        try? tips.update { $0.native.append(StoredTips.Tip(transactionId: transactionId, amount: amount)) }
    }

    /// Returns once every counted tip is on disk, both the total and the ids in one file
    public func persist() async throws {
        try requireReady()
        if tips.status != .ready { await tips.load() }
        guard tips.status == .ready else { throw StoreError.unavailable }
        try await tips.save()
    }

    // MARK: Route plan

    /// Saves the planner's stations. With both set, also writes `defaultRoute` for the Siri intent, as RN does.
    public func setRoutePlan(_ plan: RoutePlan) throws {
        try requireDefaults()
        guard plan != routePlan else { return }
        writeRoutePlan(plan)
        markEdited(["routePlan"])
    }

    public func switchDirection() throws {
        try setRoutePlan(RoutePlan(originId: routePlan.destinationId, destinationId: routePlan.originId))
    }

    // MARK: Flags

    /// Records the first launch's date once (`planner-screen-header.tsx`)
    public func recordAppInstallIfNeeded(now: Date = Date()) throws {
        try requireDefaults()
        guard flags.appInstallDate == nil else { return }
        flags.appInstallDate = now
        defaults.set(now, forKey: Key.appInstallDate)
    }

    public func setLastInAppReview(_ date: Date) throws {
        try requireDefaults()
        flags.lastInAppReview = date
        defaults.set(date, forKey: Key.lastInAppReview)
    }

    /// The rider's own choice in Privacy; an import never overrides it
    public func setDisableTelemetry(_ disabled: Bool) throws {
        try requireDefaults()
        flags.disableTelemetry = disabled
        defaults.set(disabled, forKey: Key.disableTelemetry)
        markEdited([Key.disableTelemetry])
    }

    // MARK: Language

    /// Makes `language` the app's iOS language from the next launch, and marks it as the app's own choice
    public func setLanguage(_ language: AppLanguage) throws {
        try requireDefaults()
        writeLanguage(language)
        markEdited(["language"])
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

    /// RN's `root.settings`, already through `hydrateSettingsStore`'s rules. A preference the rider changed natively
    /// keeps their value and the rest take RN's; counters are combined, and RN's tip ledger becomes the tips' baseline
    /// (replaced on a retry, so it's never counted twice).
    @discardableResult
    public func importLegacy(settings imported: AppSettings) async throws -> ImportOutcome {
        try await prepareImport()
        _ = try await tips.importLegacy(StoredTips(legacy: imported.tips)) { native, imported in
            var merged = native
            merged.legacy = imported.legacy
            return merged
        }

        let edited = editedKeys()
        var merged = imported
        func keep<T>(_ key: String, _ path: WritableKeyPath<AppSettings, T>) {
            if edited.contains(key) { merged[keyPath: path] = stored[keyPath: path] }
        }
        keep(Key.profileCode, \.profileCode)
        keep(Key.showRouteCardHeader, \.showRouteCardHeader)
        keep(Key.showHourIndex, \.showHourIndex)
        keep(Key.colorScheme, \.colorScheme)
        keep(Key.accentTheme, \.accentTheme)
        keep(Key.showThemeBackground, \.showThemeBackground)
        keep(Key.useAlternateTimeFont, \.useAlternateTimeFont)
        keep(Key.hideSlowTrains, \.hideSlowTrains)
        keep(Key.maxChanges, \.maxChanges)
        keep(Key.arrivalAlarmSound, \.arrivalAlarmSound)
        keep(Key.stationAlerts, \.stationAlerts)
        // The server may hold RN's subscription even when the rider already made a native one
        merged.stationAlertsToken = stored.stationAlertsToken ?? imported.stationAlertsToken
        // RN has no such settings, so an import leaves them as they are
        merged.busTransitApp = stored.busTransitApp
        merged.seenServiceUpdateIds = stored.seenServiceUpdateIds
        merged.trainSearchCount = max(stored.trainSearchCount, imported.trainSearchCount)
        merged.seenTrainInfoPrompt = stored.seenTrainInfoPrompt || imported.seenTrainInfoPrompt
        merged.seenUrgentMessagesIds =
            stored.seenUrgentMessagesIds
            + imported.seenUrgentMessagesIds.filter { !stored.seenUrgentMessagesIds.contains($0) }

        write(merged)
        return edited.isDisjoint(with: Self.plist(AppSettings()).keys) ? .imported : .merged
    }

    /// RN's `root.routePlan` (station ids)
    @discardableResult
    public func importLegacy(routePlan imported: RoutePlan) async throws -> ImportOutcome {
        try await prepareImport()
        guard !editedKeys().contains("routePlan") else { return .keptNative }
        writeRoutePlan(imported)
        return .imported
    }

    /// RN's loose flags. The earlier install date and the later review win; a telemetry choice made natively stays.
    @discardableResult
    public func importLegacy(flags imported: AppFlags) async throws -> ImportOutcome {
        try await prepareImport()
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

    /// RN's telemetry choice, once fully known (`user.disableTelemetry`, else `telemetry_disabled`, or off when it
    /// couldn't be read). A choice the rider made natively stays.
    @discardableResult
    public func importLegacy(disableTelemetry imported: Bool) async throws -> ImportOutcome {
        try await prepareImport()
        guard !editedKeys().contains(Key.disableTelemetry) else { return .keptNative }
        flags.disableTelemetry = imported
        defaults.set(imported, forKey: Key.disableTelemetry)
        return .imported
    }

    /// RN's `appLanguage`. As at RN's launch (`_layout.tsx`), a language picked in iOS Settings wins over it.
    @discardableResult
    public func importLegacy(appLanguage imported: AppLanguage?) async throws -> ImportOutcome {
        try await prepareImport()
        guard !editedKeys().contains("language") else { return .keptNative }
        guard let chosen = languageChangedInIOSSettings ?? imported else { return .keptNative }
        writeLanguage(chosen)
        return .imported
    }

    // MARK: Reset

    /// "Delete all data": settings, tips, the route plan (and `defaultRoute`) and the flags go; the telemetry choice
    /// and the language stay. Imports are refused from then on in this process.
    public func reset() async throws {
        importsClosed = true
        // Writing the defaults while they read as empty would lose the telemetry choice and the language
        if status != .ready { await load() }
        try requireReady()
        try await tips.reset()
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

    private func requireReady() throws {
        switch status {
        case .ready: return
        case .notLoaded: throw StoreError.notLoaded
        case .unavailable: throw StoreError.unavailable
        }
    }

    private func requireDefaults() throws {
        if !defaultsRead { try requireReady() }
    }

    /// Loads first, so an import never merges into settings read before the first unlock
    private func prepareImport() async throws {
        if status != .ready { await load() }
        guard !importsClosed else { throw StoreError.importClosed }
        try requireReady()
    }

    func editedKeys() -> Set<String> {
        Set(defaults.stringArray(forKey: Key.nativeEdited) ?? [])
    }

    private func markEdited(_ keys: [String]) {
        let edited = defaults.stringArray(forKey: Key.nativeEdited) ?? []
        let added = keys.filter { !edited.contains($0) }
        guard !added.isEmpty else { return }
        defaults.set(edited + added, forKey: Key.nativeEdited)
    }

    /// Writes the keys that changed and returns them. Tips aren't written here.
    @discardableResult
    private func write(_ next: AppSettings) -> [String] {
        let old = Self.plist(stored)
        var changed: [String] = []
        for (key, value) in Self.plist(next) where !Self.isEqual(old[key] ?? nil, value) {
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            changed.append(key)
        }
        stored = next
        stored.tips = TipLedger()
        return changed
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

    private static func protectedDataAvailable(in directory: URL?) -> Bool {
        guard let directory else { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data().write(
                to: directory.appending(path: probeName),
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            return false
        }
    }

    private static func appleLanguage(_ defaults: UserDefaults) -> String? {
        defaults.stringArray(forKey: Key.appleLanguages)?.first
    }

    private static func plist(_ settings: AppSettings) -> [String: Any?] {
        [
            Key.seenUrgentMessagesIds: settings.seenUrgentMessagesIds,
            Key.profileCode: settings.profileCode,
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
            Key.stationAlerts: settings.stationAlerts.map { alert in
                var entry: [String: Any] = ["stationId": alert.stationId]
                entry["lineIds"] = alert.lineIds
                entry["dayTypes"] = alert.dayTypes?.map(\.rawValue)
                return entry
            },
            Key.stationAlertsToken: settings.stationAlertsToken,
            Key.busTransitApp: settings.busTransitApp?.rawValue,
            Key.seenServiceUpdateIds: settings.seenServiceUpdateIds,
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
        settings.stationAlerts =
            (value(Key.stationAlerts, [[String: Any]].self) ?? []).compactMap { entry -> StationAlert? in
                guard let stationId = entry["stationId"] as? String else { return nil }
                return StationAlert(
                    stationId: stationId, lineIds: entry["lineIds"] as? [String],
                    dayTypes: (entry["dayTypes"] as? [String])?.compactMap(DayType.init))
            }
            .normalized()
        settings.stationAlertsToken = value(Key.stationAlertsToken)
        settings.busTransitApp = value(Key.busTransitApp, String.self).flatMap(TransitApp.init)
        settings.seenServiceUpdateIds = value(Key.seenServiceUpdateIds) ?? []
        return settings
    }
}

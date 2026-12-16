import BetterRailKit
import Foundation

extension LegacySnapshot {
    /// Reads and parses the RN app's data. Pure apart from reading the files; writes nothing.
    /// - Parameters:
    ///   - now: for the rules that drop departed one-time rides and vouchers a day past arrival
    ///   - deviceTimeZone: the zone RN's wall-clock timestamps (voucher and overtaking times) were read in
    public static func read(
        storage: AsyncStorageReader = .live(), defaults: LegacyDefaults = .standard(), now: Date = .now,
        deviceTimeZone: TimeZone = .current
    ) -> LegacySnapshot {
        switch storage.read() {
        case .absent: LegacyParser.parse(AsyncStorageValues(), defaults: defaults, now: now, deviceTimeZone: deviceTimeZone)
        case .present(let values): LegacyParser.parse(values, defaults: defaults, now: now, deviceTimeZone: deviceTimeZone)
        case .unreadable(let reason): .all(.unreadable, reason: reason)
        case .locked: .all(.locked)
        }
    }
}

/// Parses AsyncStorage's `root` blob and loose keys, repeating each store's `hydrate*` rules (`setup-root-store.ts`),
/// as Android's `LegacyParser` does. Lenient within a store: unknown keys are ignored and fields fall back to RN's
/// defaults. But a store that can't be read as a whole, or a list entry whose loss would lose the rider's data (rides,
/// vouchers, the alarm), makes that store unreadable rather than shorter; one broken store never blocks the others.
public enum LegacyParser {
    static let trainInfoPromptSearchThreshold = 2

    public static func parse(
        _ storage: AsyncStorageValues, defaults: LegacyDefaults, now: Date, deviceTimeZone: TimeZone = .current
    ) -> LegacySnapshot {
        // The root blob, or the outcome every store in it gets when it can't be used
        var root: [String: Any] = [:]
        var rootOutcome: LegacyRead<Never>?
        switch storage.read("root") {
        case .present(let text):
            switch LegacyJSON.parse(text) {
            // RN's `load` reads JSON null as nothing saved
            case is NSNull: rootOutcome = .absent
            case let object as [String: Any]: root = object
            default: rootOutcome = .unreadable(reason: "root isn't a JSON object")
            }
        case .absent: rootOutcome = .absent
        case .unreadable(let reason): rootOutcome = .unreadable(reason: reason)
        case .locked: rootOutcome = .locked
        }

        func store<T: Sendable>(_ key: String, _ parse: ([String: Any]) throws(LegacyJSON.Failure) -> T)
            -> LegacyRead<T>
        {
            switch rootOutcome {
            case .unreadable(let reason): return .unreadable(reason: reason)
            case .locked: return .locked
            case .absent: return .absent
            case nil: break
            }
            let node = root[key]
            if LegacyJSON.isNull(node) { return .absent }
            guard let node = node as? [String: Any] else { return .unreadable(reason: "\(key) isn't an object") }
            do {
                return .present(try parse(node))
            } catch {
                return .unreadable(reason: "\(key): \(error.reason)")
            }
        }

        return LegacySnapshot(
            routePlan: store("routePlan", routePlan),
            recentSearches: store("recentSearches", recentSearches),
            favorites: store("favoriteRoutes", favorites),
            settings: store("settings", settings),
            ride: store("ride") { node throws(LegacyJSON.Failure) in try ride(node, deviceTimeZone: deviceTimeZone) },
            user: store("user") { LegacyUser(disableTelemetry: LegacyJSON.bool($0["disableTelemetry"])) },
            vouchers: store("vouchers") { node throws(LegacyJSON.Failure) in
                try vouchers(node, now: now, deviceTimeZone: deviceTimeZone)
            },
            recurringRides: store("recurringRides") { node throws(LegacyJSON.Failure) in
                try recurringRides(node, now: now)
            },
            appFlags: appFlags(storage),
            language: language(storage, defaults: defaults),
            posthog: posthog(storage)
        )
    }

    // MARK: Root stores

    static func routePlan(_ node: [String: Any]) -> LegacyRoutePlan {
        LegacyRoutePlan(
            originId: LegacyJSON.stationId(LegacyJSON.object(node["origin"])?["id"]),
            destinationId: LegacyJSON.stationId(LegacyJSON.object(node["destination"])?["id"])
        )
    }

    static func recentSearches(_ node: [String: Any]) throws(LegacyJSON.Failure) -> [LegacyRecentSearch] {
        try LegacyJSON.strictArray(node["entries"], "entries").compactMap { entry in
            guard let entry = LegacyJSON.object(entry), let id = LegacyJSON.stationId(entry["id"]) else { return nil }
            let updatedAt = LegacyJSON.number(entry["updatedAt"]) ?? 0
            return LegacyRecentSearch(stationId: id, updatedAt: Date(timeIntervalSince1970: updatedAt / 1000))
        }
    }

    /// One entry per route id, the first kept
    static func favorites(_ node: [String: Any]) throws(LegacyJSON.Failure) -> [LegacyFavoriteRoute] {
        var seen = Set<String>()
        return try LegacyJSON.strictArray(node["routes"], "routes").compactMap { entry in
            guard let entry = LegacyJSON.object(entry), let originId = LegacyJSON.stationId(entry["originId"]),
                let destinationId = LegacyJSON.stationId(entry["destinationId"])
            else { return nil }
            let id = LegacyJSON.string(entry["id"]) ?? "\(originId)\(destinationId)"
            guard seen.insert(id).inserted else { return nil }
            let label = LegacyJSON.string(entry["label"]).flatMap { $0.isEmpty ? nil : $0 }
            return LegacyFavoriteRoute(id: id, originId: originId, destinationId: destinationId, label: label)
        }
    }

    static func settings(_ node: [String: Any]) throws(LegacyJSON.Failure) -> LegacySettings {
        var settings = LegacySettings()
        settings.seenUrgentMessagesIds = (node["seenUrgentMessagesIds"] as? [Any])?.compactMap(LegacyJSON.int) ?? []
        // The retired fares feature stored 1 for "general", an id the rail API never lists
        settings.profileCode = LegacyJSON.int(node["profileCode"]).flatMap { $0 == 1 ? nil : $0 } ?? 0
        // Strict: a lost transaction id could count a re-delivered tip twice
        let tipIds = try LegacyJSON.strictArray(node["recordedTipTransactionIds"], "recordedTipTransactionIds")
        settings.tips = TipLedger(
            totalTip: LegacyJSON.number(node["totalTip"]) ?? 0,
            recordedTipTransactionIds: tipIds.compactMap(LegacyJSON.string)
        )
        settings.showRouteCardHeader = LegacyJSON.bool(node["showRouteCardHeader"]) ?? false
        settings.showHourIndex = LegacyJSON.bool(node["showHourIndex"]) ?? false
        settings.colorScheme = LegacyJSON.string(node["colorScheme"]).flatMap { LegacyColorScheme(rawValue: $0) } ?? .automatic
        // RN's hidden themes (neon, pixel, …) aren't shipped natively, so they become the classic look
        settings.accentTheme = LegacyJSON.string(node["accentTheme"]).flatMap(AccentTheme.init) ?? .default
        settings.showThemeBackground = LegacyJSON.bool(node["showThemeBackground"]) ?? false
        settings.useAlternateTimeFont = LegacyJSON.bool(node["useAlternateTimeFont"]) ?? false
        // The old "hideCollectorTrains" counts only while the new key is missing
        let hideSlowTrains = node.keys.contains("hideSlowTrains") ? node["hideSlowTrains"] : node["hideCollectorTrains"]
        settings.hideSlowTrains = LegacyJSON.bool(hideSlowTrains) ?? false
        settings.maxChanges = LegacyJSON.int(node["maxChanges"]).flatMap { $0 == 0 || $0 == 1 ? $0 : nil }
        // Number.isSafeInteger, then capped at the prompt's threshold
        if let count = LegacyJSON.int(node["trainSearchCount"]), count >= 0, count <= 9_007_199_254_740_991 {
            settings.trainSearchCount = min(count, trainInfoPromptSearchThreshold)
        }
        settings.seenTrainInfoPrompt = LegacyJSON.bool(node["seenTrainInfoPrompt"]) ?? false
        settings.arrivalAlarmSound =
            LegacyJSON.string(node["arrivalAlarmSound"]).flatMap { ArrivalAlarmSound(rawValue: $0) } ?? .default
        settings.stationAlerts = stationAlerts(node)
        // `normalizeRegisteredToken`: an older build's `stationAlertsRegistered: true` kept no token
        settings.stationAlertsToken =
            LegacyJSON.string(node["stationAlertsToken"])
            ?? (LegacyJSON.bool(node["stationAlertsRegistered"]) == true ? "" : nil)
        return settings
    }

    /// `normalizeStationAlerts`: the alerts as persisted, dropping anything malformed and a station's second entry.
    /// The old per-station list (`stationsNotifications`) migrates to every line, always.
    static func stationAlerts(_ node: [String: Any]) -> [StationAlert] {
        let alerts: [StationAlert]
        if let stored = node["stationAlerts"] as? [Any] {
            alerts = stored.compactMap { item -> StationAlert? in
                guard let item = LegacyJSON.object(item), let stationId = LegacyJSON.string(item["stationId"])
                else { return nil }
                return StationAlert(
                    stationId: stationId,
                    lineIds: (item["lineIds"] as? [Any])?.compactMap(LegacyJSON.string),
                    dayTypes: (item["dayTypes"] as? [Any])?.compactMap { LegacyJSON.string($0).flatMap(DayType.init) })
            }
        } else if let stations = node["stationsNotifications"] as? [Any] {
            alerts = stations.compactMap { LegacyJSON.string($0).map { StationAlert(stationId: $0) } }
        } else {
            alerts = []
        }
        return alerts.normalized()
    }

    static func ride(_ node: [String: Any], deviceTimeZone: TimeZone) throws(LegacyJSON.Failure) -> LegacyRide {
        var route: RouteItem?
        if let stored = node["route"], !LegacyJSON.isNull(stored) {
            // Without its route the live ride can't be shown or ended on arrival
            do {
                let data = try JSONSerialization.data(withJSONObject: stored, options: .fragmentsAllowed)
                route = try JSONDecoder().decode(LegacyRoute.self, from: data).route(deviceTimeZone: deviceTimeZone)
            } catch {
                throw LegacyJSON.Failure("route: \((error as? LegacyJSON.Failure)?.reason ?? "\(error)")")
            }
        }
        var alarm: ArrivalAlarm?
        if let stored = node["arrivalAlarm"], !LegacyJSON.isNull(stored) {
            // Imported without it, the device's real alarm would be cancelled
            guard let object = LegacyJSON.object(stored),
                let parsed = arrivalAlarm(object)
            else { throw LegacyJSON.Failure("arrivalAlarm") }
            alarm = parsed
        }
        let state = ArrivalAlarmRideState(
            id: LegacyJSON.string(node["id"]),
            route: route,
            arrivalAlarm: alarm,
            arrivalAlarmStops: (node["arrivalAlarmStops"] as? [Any])?.compactMap(LegacyJSON.int),
            arrivalAlarmRangStops: (node["arrivalAlarmRangStops"] as? [Any])?.compactMap(LegacyJSON.int) ?? [],
            pendingArrivalAlarmRemoval: LegacyJSON.string(node["pendingArrivalAlarmRemoval"])
        )
        return LegacyRide(state: state, rideCount: LegacyJSON.int(node["rideCount"]) ?? 0)
    }

    /// Nil when it can't be matched to the device's alarm: no ids, lead time or stops, or a stop that doesn't decode.
    private static func arrivalAlarm(_ node: [String: Any]) -> ArrivalAlarm? {
        let stops = LegacyJSON.all(node["stops"]) { stop -> ArrivalAlarm.Stop? in
            guard let stop = LegacyJSON.object(stop), let train = LegacyJSON.int(stop["train"]),
                let millis = LegacyJSON.number(stop["fireDate"])
            else { return nil }
            // Real epoch milliseconds, as the native module reported AlarmKit's dates (`RNBetterRail.swift`)
            return ArrivalAlarm.Stop(train: train, fireDate: Date(timeIntervalSince1970: millis / 1000))
        }
        guard let stops, let rideId = LegacyJSON.string(node["rideId"]), let alarmId = LegacyJSON.string(node["alarmId"]),
            let leadMinutes = LegacyJSON.int(node["leadMinutes"]), !stops.isEmpty
        else { return nil }
        let sound = LegacyJSON.string(node["sound"]).flatMap { ArrivalAlarmSound(rawValue: $0)?.rawValue }
        return ArrivalAlarm(rideId: rideId, alarmId: alarmId, leadMinutes: leadMinutes, stops: stops, sound: sound)
    }

    /// Kept until a day past arrival, as `hydrateVouchersStore` does. A ticket that can't be decoded fails the store.
    static func vouchers(_ node: [String: Any], now: Date, deviceTimeZone: TimeZone) throws(LegacyJSON.Failure)
        -> VouchersState
    {
        let vouchers = try LegacyJSON.strictArray(node["vouchers"], "vouchers").map {
            entry throws(LegacyJSON.Failure) in
            guard let entry = LegacyJSON.object(entry) else { throw LegacyJSON.Failure("voucher isn't an object") }
            // Train times are RN's wall-clock convention; createdAt is `Date.now()`
            let legacyTime = { (key: String) in
                LegacyJSON.number(entry[key]).flatMap { IsraelTime.date(fromLegacyMillis: $0, deviceTimeZone: deviceTimeZone) }
            }
            guard let code = LegacyJSON.string(entry["confirmationCode"]),
                let trainNumber = LegacyJSON.int(entry["trainNumber"]),
                let departureDate = LegacyJSON.string(entry["departureDate"]),
                let departureTime = legacyTime("departureTime"), let arrivalTime = legacyTime("arrivalTime"),
                let fromStationId = LegacyJSON.int(entry["fromStationId"]),
                let toStationId = LegacyJSON.int(entry["toStationId"]),
                let passengers = LegacyJSON.int(entry["passengers"])
            else { throw LegacyJSON.Failure("voucher fields") }
            return Voucher(
                confirmationCode: code, trainNumber: trainNumber, departureDate: departureDate,
                departureTime: departureTime, arrivalTime: arrivalTime, fromStationId: fromStationId,
                toStationId: toStationId, passengers: passengers, phone: LegacyJSON.string(entry["phone"]) ?? "",
                createdAt: Date(timeIntervalSince1970: (LegacyJSON.number(entry["createdAt"]) ?? 0) / 1000)
            )
        }
        return VouchersState(vouchers: vouchers, phone: LegacyJSON.string(node["phone"]) ?? "").pruned(at: now)
    }

    /// One-time rides whose train left are dropped (`hydrateRecurringRidesStore`). A ride that can't be decoded fails
    /// the store: a shorter list would sync as the rider removing it.
    static func recurringRides(_ node: [String: Any], now: Date) throws(LegacyJSON.Failure) -> RecurringRidesState {
        let rides = try LegacyJSON.strictArray(node["rides"], "rides").map { entry throws(LegacyJSON.Failure) in
            guard let entry = LegacyJSON.object(entry), let id = LegacyJSON.string(entry["id"]),
                let originId = LegacyJSON.int(entry["originId"]),
                let destinationId = LegacyJSON.int(entry["destinationId"]),
                let departureTime = LegacyJSON.string(entry["departureTime"]),
                // Every weekday must read: a dropped one would sync as the rider removing that day
                let days = LegacyJSON.all(entry["days"], LegacyJSON.int),
                let leadMinutes = LegacyJSON.int(entry["leadMinutes"]),
                let mode = LegacyJSON.string(entry["mode"]).flatMap({ RecurringRideMode(rawValue: $0) })
            else { throw LegacyJSON.Failure("ride fields") }
            return RecurringRide(
                id: id, originId: originId, destinationId: destinationId,
                viaStationId: try LegacyJSON.optional(entry["viaStationId"], "viaStationId", LegacyJSON.int),
                departureTime: departureTime, days: days,
                date: try LegacyJSON.optional(entry["date"], "date", LegacyJSON.string), leadMinutes: leadMinutes,
                mode: mode, enabled: try LegacyJSON.optional(entry["enabled"], "enabled", LegacyJSON.bool) ?? true,
                skipDates: try LegacyJSON.optional(entry["skipDates"], "skipDates") {
                    LegacyJSON.all($0, LegacyJSON.string)
                } ?? []
            )
        }
        return RecurringRidesState(loading: rides, now: now)
    }

    // MARK: Loose keys

    static let appFlagKeys = [
        "telemetry_disabled", "appInstallDate", "lastInAppReview", "device_last_sync", "posthog_user_properties",
        "posthog_user_properties_sent", "seenLiveAnnouncement",
    ]

    /// Bookkeeping, lenient per key except the telemetry opt-out; absent only when none was ever written. A key whose
    /// file couldn't be read leaves the store unreadable, so the opt-out never looks resolved.
    static func appFlags(_ storage: AsyncStorageValues) -> LegacyRead<LegacyAppFlags> {
        if let key = appFlagKeys.first(where: { storage.unreadableKeys[$0] != nil }) {
            return .unreadable(reason: "\(key): \(storage.unreadableKeys[key] ?? "")")
        }
        guard appFlagKeys.contains(where: { storage.values[$0] != nil }) else { return .absent }
        func value(_ key: String) -> Any? { storage.values[key].map(LegacyJSON.plain) }
        func properties(_ key: String) -> [String: String]? {
            LegacyJSON.object(value(key))?.compactMapValues(LegacyJSON.string)
        }
        let telemetryDisabled: Bool?
        do {
            telemetryDisabled = try LegacyJSON.optional(value("telemetry_disabled"), "telemetry_disabled", LegacyJSON.bool)
        } catch {
            return .unreadable(reason: error.reason)
        }
        return .present(
            LegacyAppFlags(
                telemetryDisabled: telemetryDisabled,
                appInstallDate: LegacyJSON.isoDate(value("appInstallDate")),
                lastInAppReview: LegacyJSON.isoDate(value("lastInAppReview")),
                deviceLastSync: LegacyJSON.string(value("device_last_sync")),
                posthogUserProperties: properties("posthog_user_properties"),
                posthogUserPropertiesSent: properties("posthog_user_properties_sent"),
                seenLiveAnnouncement: LegacyJSON.isoDate(value("seenLiveAnnouncement"))
            )
        )
    }

    /// A language picked in iOS Settings since the app last synced it wins over the stored one (`_layout.tsx`).
    static func language(_ storage: AsyncStorageValues, defaults: LegacyDefaults) -> LegacyRead<AppLanguage> {
        if let synced = defaults.syncedAppleLanguage, !synced.isEmpty,
            let picked = defaults.appleLanguages?.first?.split(separator: "-").first.map(String.init),
            picked != synced, let language = AppLanguage(rawValue: picked)
        {
            return .present(language)
        }
        switch storage.read("appLanguage") {
        case .present(let text):
            // RN never stored another code; anything else leaves the device language
            return LegacyJSON.string(LegacyJSON.plain(text)).flatMap { AppLanguage(rawValue: $0) }.map { .present($0) } ?? .absent
        case .absent: return .absent
        case .unreadable(let reason): return .unreadable(reason: reason)
        case .locked: return .locked
        }
    }

    /// posthog-react-native's `{version, content}` file; its `distinct_id` falls back to `anonymous_id` as the SDK's does
    static func posthog(_ storage: AsyncStorageValues) -> LegacyRead<LegacyPostHogIdentity> {
        switch storage.read(".posthog-rn.json") {
        case .present(let text):
            // The opt-out gates every event: a malformed file is unreadable, never an identity that's opted in
            guard let file = LegacyJSON.object(LegacyJSON.parse(text)), let content = LegacyJSON.object(file["content"])
            else { return .unreadable(reason: ".posthog-rn.json has no content object") }
            do {
                var ids: [String] = []
                for key in ["distinct_id", "anonymous_id"] {
                    if let id = try LegacyJSON.optional(content[key], key, LegacyJSON.string) { ids.append(id) }
                }
                let optedOut = try LegacyJSON.optional(content["opted_out"], "opted_out", LegacyJSON.bool)
                return .present(
                    LegacyPostHogIdentity(distinctId: ids.first { !$0.isEmpty }, optedOut: optedOut ?? false)
                )
            } catch {
                return .unreadable(reason: ".posthog-rn.json: \(error.reason)")
            }
        case .absent: return .absent
        case .unreadable(let reason): return .unreadable(reason: reason)
        case .locked: return .locked
        }
    }
}

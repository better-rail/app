import Foundation

/// The other expo-router screens a `betterrail://` link reaches (`apps/mobile/app`), with the params each reads.
/// Params are the raw text RN's `useLocalSearchParams` gives, empty as nil. Screens that read their data from in-memory
/// stores (route details, train info) open as RN does, with whatever those stores hold.
public enum AppScreen: Sendable, Hashable {
    public enum Settings: String, Sendable, Hashable, CaseIterable {
        case about
        case alarmSound = "alarm-sound"
        case language
        case live
        case privacy
        case tipJar = "tip-jar"
        case uiSettings = "ui-settings"
    }

    public enum LiveAnnouncement: String, Sendable, Hashable, CaseIterable {
        case dynamicIsland = "dynamic-island"
        case liveActivity = "live-activity"
        case startRide = "start-ride"
        case supportUs = "support-us"
    }

    case filter
    case livePermissions
    /// `rideId` opens a saved ride; otherwise the stations and `departureAt` (an RN timestamp) prefill a new one
    case recurringRide(
        rideId: String?, originId: String?, destinationId: String?, viaStationId: String?, departureAt: String?
    )
    case routeDetails
    /// `selectionType` is origin, destination or via; the id lists are comma-separated
    case selectStation(
        selectionType: String?, stationIds: String?, currentStationId: String?, trainStartId: String?,
        samePlatformIds: String?, acrossPlatformIds: String?
    )
    case stationHours(stationId: String?)
    case trainInfoPrompt
    case activeRide
    case announcements
    case urgentAnnouncements
    /// nil is the announcement's first page
    case liveAnnouncement(LiveAnnouncement?)
    case paywall
    /// nil is the settings list
    case settings(Settings?)
    case trainInfo
    case voucherOrder
    case voucherCode(phone: String?)
    case voucherPassengers(phone: String?)
    case voucherTicket(code: String?)
    /// nil is the announcement, then steps 1 to 3
    case widgetOnboarding(step: Int?)

    /// The screen at an expo-router path ("settings/tip-jar"), reading its params with `param`; nil for no screen.
    static func at(path: String, param: (String) -> String?) -> AppScreen? {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count <= 2 else { return nil }
        switch (parts.first ?? "", parts.count > 1 ? parts[1] : nil) {
        case ("filter", nil): return .filter
        case ("live-permissions", nil): return .livePermissions
        case ("recurring-ride", nil):
            return .recurringRide(
                rideId: param("rideId"), originId: param("originId"), destinationId: param("destinationId"),
                viaStationId: param("viaStationId"), departureAt: param("departureAt")
            )
        case ("route-details", nil): return .routeDetails
        case ("select-station", nil):
            return .selectStation(
                selectionType: param("selectionType"), stationIds: param("stationIds"),
                currentStationId: param("currentStationId"), trainStartId: param("trainStartId"),
                samePlatformIds: param("samePlatformIds"), acrossPlatformIds: param("acrossPlatformIds")
            )
        case ("station-hours", nil): return .stationHours(stationId: param("stationId"))
        case ("train-info-prompt", nil): return .trainInfoPrompt
        case ("active-ride", nil): return .activeRide
        case ("announcements", nil): return .announcements
        case ("announcements", "urgent"): return .urgentAnnouncements
        case ("live-announcement", nil): return .liveAnnouncement(nil)
        case ("live-announcement", let page?): return LiveAnnouncement(rawValue: page).map { .liveAnnouncement($0) }
        case ("paywall", nil): return .paywall
        case ("settings", nil): return .settings(nil)
        case ("settings", let page?): return Settings(rawValue: page).map { .settings($0) }
        case ("train-info", nil): return .trainInfo
        case ("voucher", nil): return .voucherOrder
        case ("voucher", "code"): return .voucherCode(phone: param("phone"))
        case ("voucher", "passengers"): return .voucherPassengers(phone: param("phone"))
        case ("voucher", "ticket"): return .voucherTicket(code: param("code"))
        case ("widget-onboarding", nil): return .widgetOnboarding(step: nil)
        case ("widget-onboarding", "step-1"): return .widgetOnboarding(step: 1)
        case ("widget-onboarding", "step-2"): return .widgetOnboarding(step: 2)
        case ("widget-onboarding", "step-3"): return .widgetOnboarding(step: 3)
        default: return nil
        }
    }
}

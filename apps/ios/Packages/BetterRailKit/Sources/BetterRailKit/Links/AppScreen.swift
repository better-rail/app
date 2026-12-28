import Foundation

/// The other expo-router screens a `betterrail://` link reaches (`apps/mobile/app`), with the params each reads.
/// Params are the raw text RN's `useLocalSearchParams` gives, empty as nil. Screens that read their data from in-memory
/// stores (route details, train info) open as RN does, with whatever those stores hold. Screens not ported (station
/// hours, live permissions, announcements, the live announcement, the paywall) aren't recognized, so they open nothing.
public enum AppScreen: Sendable, Hashable {
    public enum Settings: String, Sendable, Hashable, CaseIterable {
        case about
        case alarmSound = "alarm-sound"
        case language
        case live
        case privacy
        case tipJar = "tip-jar"
        case uiSettings = "ui-settings"
        /// The stations followed for alerts
        case notifications
        /// Every station, to follow or stop following
        case notificationsStations = "notifications-stations"
    }

    case filter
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
    case trainInfoPrompt
    case activeRide
    /// nil is the settings list
    case settings(Settings?)
    case trainInfo
    case voucherOrder
    case voucherCode(phone: String?)
    case voucherPassengers(phone: String?)
    case voucherTicket(code: String?)
    /// nil is the announcement, then steps 1 to 3
    case widgetOnboarding(step: Int?)
    case serviceStatus
    case serviceLine(lineId: String?)
    case serviceLineTrain(lineId: String?, trainNumber: Int?)
    case serviceStation(stationId: String?)
    /// The station's card on the main stack
    case station(stationId: String)
    /// One followed station's alerts, in the settings
    case stationAlertSettings(stationId: String?)

    /// The screen at an expo-router path ("settings/tip-jar"), reading its params with `param`; nil for no screen.
    static func at(path: String, param: (String) -> String?) -> AppScreen? {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count <= 2 else { return nil }
        switch (parts.first ?? "", parts.count > 1 ? parts[1] : nil) {
        case ("filter", nil): return .filter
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
        case ("train-info-prompt", nil): return .trainInfoPrompt
        case ("active-ride", nil): return .activeRide
        case ("settings", nil): return .settings(nil)
        case ("settings", "notifications-station"): return .stationAlertSettings(stationId: param("stationId"))
        case ("service-status", nil): return .serviceStatus
        case ("service-status", "line"): return .serviceLine(lineId: param("lineId"))
        case ("service-status", "train"):
            return .serviceLineTrain(lineId: param("lineId"), trainNumber: param("trainNumber").flatMap(Int.init))
        case ("service-status", "station"): return .serviceStation(stationId: param("stationId"))
        case ("station", nil): return param("stationId").map { .station(stationId: $0) }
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

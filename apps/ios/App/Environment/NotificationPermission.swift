import BetterRailKit
import BetterRailUI
import SwiftUI
import UIKit
import UserNotifications

/// The notification permission as `use-push-permission.ts` reads it (`AlertsPermission`).
enum NotificationPermission: Sendable {
    case granted, denied, undetermined

    static func current() async -> NotificationPermission {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: .granted
        case .denied: .denied
        case .notDetermined: .undetermined
        @unknown default: .undetermined
        }
    }

    /// Asks the rider; the system only asks once
    static func request() async -> NotificationPermission {
        let allowed =
            (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]))
            ?? false
        return allowed ? .granted : await current()
    }

    /// The app's page in the device settings, where a refused permission is turned back on
    @MainActor static func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

extension AppEnvironment {
    /// `usePushPermission().ensure`: whether notifications are allowed, after asking if need be. Lists kept while
    /// notifications were off reach the server once they are allowed, without waiting for a change.
    /// - Parameter source: names the asker in analytics
    func ensureNotifications(source: String) async -> Bool {
        var permission = await NotificationPermission.current()
        if permission == .undetermined {
            permission = await NotificationPermission.request()
            if permission == .granted {
                telemetry.track("notification_permission_granted", ["source": source])
                stationAlerts.syncNow()
            }
        }
        return permission == .granted
    }

    // `use-station-alert.ts`: following a station, and tuning which of its lines and days count. The syncer hears
    // every change to the list through `followStationAlerts`.

    /// The lines following the station starts with: the ones between the rider's stations, for whom the rest of what
    /// calls there is noise. nil is every line.
    func suggestedAlertLines(at stationId: String) -> [String]? {
        UserLines.alertLineIds(
            at: stationId, for: UserLines.routes(plan: settings.routePlan, favorites: favorites.routes))
    }

    /// Follows the station on the rider's lines there, once notifications are allowed. When they aren't, the caller points at the
    /// device settings (`notificationsDeniedAlert`); when the list is full, it says so (`stationLimitAlert`)
    func followStation(_ stationId: String, source: String, permissionSource: String = "station_alerts") async
        -> StationFollowResult
    {
        guard settings.settings.stationAlerts.canFollow(stationId) else { return .full }
        guard await ensureNotifications(source: permissionSource) else { return .notificationsOff }
        telemetry.track("station_alert_enabled", ["stationId": stationId, "source": source])
        let lineIds = suggestedAlertLines(at: stationId)
        try? settings.update { $0.stationAlerts.follow(stationId, lineIds: lineIds) }
        return .followed
    }

    func unfollowStation(_ stationId: String, source: String) {
        telemetry.track("station_alert_disabled", ["stationId": stationId, "source": source])
        try? settings.update { $0.stationAlerts.unfollow(stationId) }
    }

    func restoreStationAlert(_ alert: StationAlert, at index: Int? = nil, source: String) {
        telemetry.track("station_alert_restored", ["stationId": alert.stationId, "source": source])
        try? settings.update { $0.stationAlerts.restore(alert, at: index) }
    }

    func restoreStationAlerts(_ alerts: [StationAlert], source: String) {
        guard !alerts.isEmpty else { return }
        telemetry.track("station_alerts_restored_all", ["source": source, "count": String(alerts.count)])
        try? settings.update { $0.stationAlerts.restoreAll(alerts) }
    }

    /// nil is every line
    func setStationAlertLines(_ lineIds: [String]?, for stationId: String) {
        telemetry.track(
            "station_alert_lines_changed", ["stationId": stationId, "lines": lineIds?.joined(separator: ",") ?? "all"])
        try? settings.update { $0.stationAlerts.setLines(lineIds, for: stationId) }
    }

    /// nil is always
    func setStationAlertDays(_ dayTypes: [DayType]?, for stationId: String) {
        telemetry.track(
            "station_alert_days_changed",
            ["stationId": stationId, "days": dayTypes?.map(\.rawValue).joined(separator: ",") ?? "always"])
        try? settings.update { $0.stationAlerts.setDays(dayTypes, for: stationId) }
    }
}

extension View {
    /// `ensure`'s alert when notifications were refused: what is off, and the way to the device settings
    /// The list already holds as many stations as the server takes
    func stationLimitAlert(isPresented: Binding<Bool>) -> some View {
        alert(Localized.string("stationAlerts.settingsTitle"), isPresented: isPresented) {
            Button(Localized.string("common.ok"), role: .cancel) {}
        } message: {
            Text(NativeStrings.string("stationAlerts.stationLimit"))
        }
    }

    func notificationsDeniedAlert(isPresented: Binding<Bool>, title: String) -> some View {
        alert(title, isPresented: isPresented) {
            Button(Localized.string("common.cancel"), role: .cancel) {}
            Button(Localized.string("stationAlerts.openSettings")) { NotificationPermission.openSettings() }
        } message: {
            Text(Localized.string("stationAlerts.permissionDenied"))
        }
    }

    /// Keeps `permission` in step with the device settings: read now and whenever the app comes back to the
    /// foreground, since it can change while the app is away
    func readsNotificationPermission(into permission: Binding<NotificationPermission?>) -> some View {
        modifier(NotificationPermissionReader(permission: permission))
    }
}

private struct NotificationPermissionReader: ViewModifier {
    @Binding var permission: NotificationPermission?
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.task(id: scenePhase) {
            if scenePhase == .active { permission = await NotificationPermission.current() }
        }
    }
}

/// What following a station came to
enum StationFollowResult {
    case followed
    /// Notifications aren't allowed
    case notificationsOff
    /// The list already holds as many stations as the server takes
    case full
}

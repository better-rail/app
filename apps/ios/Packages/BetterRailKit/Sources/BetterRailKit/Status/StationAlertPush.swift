import Foundation

/// The data a station alert push carries (`StationAlertPayload` in `open-station-alert.ts`, sent by
/// `apps/api/src/station-alerts/notify.ts`): `type` and `stationId` beside the `aps` dictionary.
public struct StationAlertPush: Sendable, Hashable {
    public static let type = "station-alert"

    public var stationId: String

    public init(stationId: String) {
        self.stationId = stationId
    }

    /// nil for any other notification (`isStationAlertPayload`)
    public init?(userInfo: [AnyHashable: Any]) {
        guard userInfo["type"] as? String == Self.type, let stationId = userInfo["stationId"] as? String,
            !stationId.isEmpty
        else { return nil }
        self.stationId = stationId
    }

    /// Whether to present a notification while the app is open: a station alert is a plain APNs alert, shown either
    /// way (`shouldPresentAlert` in `notification-helpers.ts`)
    public static func shouldPresent(payload: [AnyHashable: Any]) -> Bool {
        StationAlertPush(userInfo: payload) != nil
    }
}

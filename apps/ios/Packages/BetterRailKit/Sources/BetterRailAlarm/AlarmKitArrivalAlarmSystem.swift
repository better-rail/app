// AlarmKit behind `ArrivalAlarmSystem` (`ArrivalAlarmScheduler` in `targets/notification-service/ArrivalAlarm.swift` and
// the arrival alarm methods of `RNBetterRail.swift`). Used by the app and the notification service extension.
#if os(iOS) && canImport(AlarmKit)
import ActivityKit
import AlarmKit
import BetterRailKit
import Foundation
import SwiftUI

/// The AlarmKit metadata of every arrival alarm. Its name and shape must not change: alarms already scheduled carry it.
public struct ArrivalAlarmMetadata: AlarmMetadata {
    public let rideId: String

    public init(rideId: String) {
        self.rideId = rideId
    }
}

public struct AlarmKitArrivalAlarmSystem: ArrivalAlarmSystem {
    /// The brand's amber
    static let tint = Color(red: 251 / 255, green: 169 / 255, blue: 40 / 255)

    public init() {}

    public var authorization: ArrivalAlarmAuthorization {
        guard !ProcessInfo.processInfo.isiOSAppOnMac else { return .unsupported }
        return Self.authorization(AlarmManager.shared.authorizationState)
    }

    public func requestAuthorization() async throws -> ArrivalAlarmAuthorization {
        guard !ProcessInfo.processInfo.isiOSAppOnMac else { return .unsupported }
        return Self.authorization(try await AlarmManager.shared.requestAuthorization())
    }

    public func alarms() -> [UUID: SystemAlarmState]? {
        (try? AlarmManager.shared.alarms).map { alarms in
            Dictionary(
                alarms.map { ($0.id, $0.state == .alerting ? SystemAlarmState.alerting : .waiting) },
                uniquingKeysWith: { first, _ in first }
            )
        }
    }

    public func schedule(_ alarm: SystemAlarmRequest) async throws {
        let attributes = AlarmAttributes(
            presentation: AlarmPresentation(alert: Self.alert(title: alarm.title, stopText: alarm.stopText)),
            metadata: ArrivalAlarmMetadata(rideId: alarm.rideId),
            tintColor: Self.tint
        )
        let configuration = AlarmManager.AlarmConfiguration.alarm(
            schedule: .fixed(alarm.fireDate),
            attributes: attributes,
            sound: Self.alertSound(for: alarm.sound)
        )
        _ = try await AlarmManager.shared.schedule(id: alarm.id, configuration: configuration)
    }

    public func cancel(id: UUID) {
        try? AlarmManager.shared.cancel(id: id)
    }

    /// AlarmKit looks the file up in the app's bundle, whichever process schedules the alarm.
    static func alertSound(for id: String?) -> AlertConfiguration.AlertSound {
        ArrivalAlarmSound.fileName(for: id).map { .named($0) } ?? .default
    }

    // TODO: add an "Open ride" secondary button (train symbol, brand tint, LiveActivityIntent opening the active ride).
    private static func alert(title: String, stopText: String) -> AlarmPresentation.Alert {
        let title = LocalizedStringResource(stringLiteral: title)
        if #available(iOS 26.1, *) {
            return AlarmPresentation.Alert(title: title)
        }

        let stopButton = AlarmButton(
            text: LocalizedStringResource(stringLiteral: stopText), textColor: .white, systemImageName: "stop.circle"
        )
        return AlarmPresentation.Alert(title: title, stopButton: stopButton)
    }

    private static func authorization(_ state: AlarmManager.AuthorizationState) -> ArrivalAlarmAuthorization {
        switch state {
        case .authorized: .authorized
        case .denied: .denied
        default: .notDetermined
        }
    }
}

extension ArrivalAlarmScheduler {
    /// The scheduler the app and the notification service extension share: the App Group store and AlarmKit
    public static var live: ArrivalAlarmScheduler {
        ArrivalAlarmScheduler(store: .appGroupStore, system: AlarmKitArrivalAlarmSystem())
    }
}
#endif

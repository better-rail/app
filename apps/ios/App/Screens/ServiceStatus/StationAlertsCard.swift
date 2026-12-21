import BetterRailKit
import BetterRailUI
import SwiftUI

/// Compact station alerts card on a station's page: a one-tap switch showing the active line/day summary, a warning
/// strip if notifications are off, and a single row to customize lines & days in `StationAlertSheet`.
struct StationAlertsCard: View {
    let stationId: String
    var source = "station_card"

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appLanguage) private var language
    @State private var permission: NotificationPermission?
    /// Keeps the switch on while the OS permission dialog is presented
    @State private var isTurningOn = false
    @State private var showsSheet = false
    @State private var showsDenied = false
    @State private var showsLimit = false
    @State private var switches = 0

    var body: some View {
        let alert = environment.settings.settings.stationAlerts.alert(for: stationId)
        let lineCount = RailLines.callingOnAnyDay(at: stationId).count

        StationAlertsCardContent(
            alert: alert,
            hasMultipleLines: lineCount > 1,
            isOn: alert != nil || isTurningOn,
            isDenied: alert != nil && permission != nil && permission != .granted,
            setOn: setOn,
            customize: { showsSheet = true },
            openSettings: NotificationPermission.openSettings
        )
        .haptic(.impactLight, trigger: switches)
        .readsNotificationPermission(into: $permission)
        .notificationsDeniedAlert(isPresented: $showsDenied, title: Localized.string("stationAlerts.cardTitle"))
        .stationLimitAlert(isPresented: $showsLimit)
        .sheet(isPresented: $showsSheet) {
            StationAlertSheet(stationId: stationId, source: source)
                .appLanguage(language)
        }
    }

    private func setOn(_ on: Bool) {
        guard on else {
            switches += 1
            environment.unfollowStation(stationId, source: source)
            return
        }
        isTurningOn = true
        Task {
            let result = await environment.followStation(stationId, source: source)
            permission = await NotificationPermission.current()
            isTurningOn = false
            switch result {
            case .followed: switches += 1
            case .notificationsOff: showsDenied = true
            case .full: showsLimit = true
            }
        }
    }
}

struct StationAlertsCardContent: View {
    let alert: StationAlert?
    let hasMultipleLines: Bool
    let isOn: Bool
    var isDenied = false
    var setOn: (Bool) -> Void = { _ in }
    var customize: () -> Void = {}
    var openSettings: () -> Void = {}

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: Binding(get: { isOn }, set: { setOn($0) })) {
                HStack(spacing: Spacing[3]) {
                    Image(
                        systemName: isDenied
                            ? "bell.slash.fill"
                            : isOn ? "bell.fill" : "bell"
                    )
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(
                        isDenied
                            ? theme.colors.error
                            : isOn ? theme.colors.primary : theme.colors.label
                    )
                    .frame(width: 34, height: 34)
                    .background(
                        (isDenied
                            ? theme.colors.error.color
                            : isOn ? theme.colors.primary.color : theme.colors.label.color
                        ).opacity(0.12),
                        in: .circle
                    )
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(
                            alert != nil
                                ? NativeStrings.string("stationAlerts.alertsOn")
                                : Localized.string("stationAlerts.toggle")
                        )
                        .font(.heebo(16, weight: .semibold))
                        .foregroundStyle(theme.colors.text)

                        if let alert {
                            StationAlertSummaryLabel(
                                summary: StationAlertSummary(alert: alert, language: language),
                                fontSize: 13
                            )
                        } else {
                            Text(Localized.string("stationAlerts.cardDescription"))
                                .font(.heebo(13))
                                .foregroundStyle(theme.colors.label)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .tint(Color(uiColor: .systemGreen))
            .padding(.horizontal, Spacing[4])
            .padding(.vertical, 12)
            .accessibilityIdentifier("station-alerts-switch")

            if isDenied {
                Button(action: openSettings) {
                    HStack(alignment: .top, spacing: Spacing[3]) {
                        Image(systemName: "bell.slash.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(theme.colors.error)
                            .padding(.top, 2)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Localized.string("stationAlerts.permissionDenied"))
                                .font(.heebo(13))
                                .foregroundStyle(theme.colors.error)
                            Text(Localized.string("stationAlerts.openSettings"))
                                .font(.heebo(13, weight: .semibold))
                                .foregroundStyle(theme.colors.link)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(Spacing[3])
                    .background(
                        theme.colors.error.color.opacity(0.09),
                        in: .rect(cornerRadius: 10, style: .continuous)
                    )
                    .contentShape(.rect(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(PressedOpacityButtonStyle(opacity: 0.7))
                .padding(.horizontal, Spacing[4])
                .padding(.bottom, Spacing[3])
            }

            if alert != nil {
                Rectangle()
                    .fill(theme.colors.separator)
                    .frame(height: 1 / 3)
                    .padding(.leading, Spacing[4])
                    .accessibilityHidden(true)

                Button(action: customize) {
                    HStack(spacing: Spacing[2]) {
                        Text(
                            NativeStrings.string(
                                hasMultipleLines ? "stationAlerts.customize" : "stationAlerts.customizeDays")
                        )
                        .font(.heebo(15, weight: .medium))
                        .foregroundStyle(theme.colors.link)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.forward")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.colors.label.color.opacity(0.7))
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, Spacing[4])
                    .padding(.vertical, 12)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(StatusRowButtonStyle())
                .accessibilityIdentifier("station-alerts-customize")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.colors.tertiaryBackground, in: shape)
        .clipShape(shape)
        .animation(.snappy(duration: 0.22), value: alert != nil)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("station-alerts-card")
    }
}

#if DEBUG
#Preview("Station alerts card") {
    ScrollView {
        VStack(spacing: Spacing[4]) {
            StationAlertsCardContent(alert: nil, hasMultipleLines: true, isOn: false)
            StationAlertsCardContent(
                alert: StationAlert(stationId: "3700", lineIds: ["2"], dayTypes: [.weekday, .night]),
                hasMultipleLines: true,
                isOn: true
            )
            StationAlertsCardContent(
                alert: StationAlert(stationId: "3700"),
                hasMultipleLines: true,
                isOn: true,
                isDenied: true
            )
        }
        .padding(Spacing[4])
    }
    .background(AppTheme.default.colors.background)
    .appLanguage(.hebrew)
}
#endif

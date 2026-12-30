import BetterRailKit
import BetterRailUI
import SwiftUI

/// Compact station alerts card on a station's page: single row with leading line-color/bell indicator,
/// active summary when enabled, native `Toggle`, and tapping the row when active opens `StationAlertSheet`.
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

        StationAlertsCardContent(
            alert: alert,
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
    let isOn: Bool
    var isDenied = false
    var setOn: (Bool) -> Void = { _ in }
    var customize: () -> Void = {}
    var openSettings: () -> Void = {}

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let summary = alert.map { StationAlertSummary(alert: $0, language: language) }

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing[3]) {
                Button {
                    if alert != nil { customize() } else { setOn(true) }
                } label: {
                    HStack(spacing: Spacing[3]) {
                        StationAlertLeadingIndicator(
                            selectedLines: summary?.selectedLines ?? [],
                            isActive: isOn,
                            isPaused: isDenied
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(
                                alert != nil
                                    ? NativeStrings.string("stationAlerts.alertsOn")
                                    : Localized.string("stationAlerts.toggle")
                            )
                            .font(.heebo(16, weight: .medium))
                            .foregroundStyle(theme.colors.text)
                            .lineLimit(1)

                            if let summary {
                                Text(summary.label)
                                    .font(.heebo(14))
                                    .foregroundStyle(theme.colors.label)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("station-alerts-customize")

                Toggle(
                    Localized.string("stationAlerts.toggle"),
                    isOn: Binding(get: { isOn }, set: { setOn($0) })
                )
                .labelsHidden()
                .tint(Color(uiColor: .systemGreen))
                .accessibilityIdentifier("station-alerts-switch")
            }
            .padding(.horizontal, Spacing[4])
            .padding(.vertical, 12)

            if isDenied {
                Rectangle()
                    .fill(theme.colors.separator)
                    .frame(height: 1 / 3)
                    .accessibilityHidden(true)

                CompactAlertStatusRow(
                    label: NativeStrings.string("stationAlerts.notificationsOff"),
                    systemImage: "bell.slash.fill",
                    isError: true,
                    actionTitle: Localized.string("stationAlerts.openSettings"),
                    action: openSettings
                )
                .padding(.horizontal, Spacing[4])
                .padding(.vertical, 10)
                .background(theme.colors.error.color.opacity(0.08))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.colors.secondaryBackground, in: shape)
        .clipShape(shape)
        .animation(.snappy(duration: 0.2), value: alert != nil)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("station-alerts-card")
    }
}

#if DEBUG
#Preview("Station alerts card") {
    ScrollView {
        VStack(spacing: Spacing[4]) {
            StationAlertsCardContent(alert: nil, isOn: false)
            StationAlertsCardContent(
                alert: StationAlert(stationId: "3700", lineIds: ["2"], dayTypes: [.weekday, .night]),
                isOn: true
            )
            StationAlertsCardContent(
                alert: StationAlert(stationId: "3700"),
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

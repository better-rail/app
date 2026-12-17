import BetterRailKit
import BetterRailUI
import SwiftUI

/// `components/station-alerts-card.tsx` over `use-station-alert.ts`: the card on a station's page for being told about
/// it: a switch, and once on, whether every line calling there counts or only some, and whether always or only on
/// some of the timetable's days. The server watches the station from then on and pushes when its status changes.
struct StationAlertsCard: View {
    let stationId: String
    /// Where the card is shown, for the analytics
    var source = "station_card"

    @Environment(AppEnvironment.self) private var environment
    @State private var permission: NotificationPermission?
    /// On while the permission dialog is up, so the switch doesn't snap back under it
    @State private var isTurningOn = false
    @State private var showsDenied = false
    @State private var switches = 0
    @State private var choices = 0

    var body: some View {
        let alert = environment.settings.settings.stationAlerts.alert(for: stationId)
        StationAlertsCardContent(
            alert: alert, lines: RailLines.callingOnAnyDay(at: stationId), isOn: alert != nil || isTurningOn,
            isDenied: alert != nil && permission != nil && permission != .granted,
            setOn: setOn,
            setLines: { lines in
                choices += 1
                environment.setStationAlertLines(lines, for: stationId)
            },
            setDays: { days in
                choices += 1
                environment.setStationAlertDays(days, for: stationId)
            },
            openSettings: NotificationPermission.openSettings
        )
        .haptic(.impactLight, trigger: switches)
        .haptic(.selection, trigger: choices)
        .readsNotificationPermission(into: $permission)
        .notificationsDeniedAlert(isPresented: $showsDenied, title: Localized.string("stationAlerts.cardTitle"))
    }

    private func setOn(_ on: Bool) {
        guard on else {
            switches += 1
            environment.unfollowStation(stationId, source: source)
            return
        }
        isTurningOn = true
        Task {
            let followed = await environment.followStation(stationId, source: source)
            permission = await NotificationPermission.current()
            isTurningOn = false
            if followed { switches += 1 } else { showsDenied = true }
        }
    }
}

struct StationAlertsCardContent: View {
    let alert: StationAlert?
    /// The lines the alerts can be limited to
    let lines: [RailLine]
    let isOn: Bool
    /// Followed, but the system won't show the alerts
    var isDenied = false
    var setOn: (Bool) -> Void = { _ in }
    var setLines: ([String]?) -> Void = { _ in }
    var setDays: ([DayType]?) -> Void = { _ in }
    var openSettings: () -> Void = {}

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing[3]) {
            Toggle(isOn: Binding(get: { isOn }, set: setOn)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Localized.string("stationAlerts.toggle"))
                        .font(.heebo(16, weight: .semibold))
                        .foregroundStyle(theme.colors.text)
                    Text(Localized.string("stationAlerts.cardDescription"))
                        .font(.heebo(14))
                        .foregroundStyle(theme.colors.label)
                }
            }
            .tint(.green)
            .accessibilityIdentifier("station-alerts-switch")

            if isDenied {
                Button(action: openSettings) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Localized.string("stationAlerts.permissionDenied"))
                            .font(.heebo(14))
                            .foregroundStyle(theme.colors.error)
                        Text(Localized.string("stationAlerts.openSettings"))
                            .font(.heebo(14, weight: .semibold))
                            .foregroundStyle(theme.colors.link)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
            }

            if let alert {
                if !lines.isEmpty {
                    group(Localized.string("stationAlerts.linesHint")) {
                        ChoiceChip(label: Localized.string("stationAlerts.allLines"), isSelected: alert.lineIds == nil) {
                            if alert.lineIds != nil { setLines(nil) }
                        }
                        ForEach(lines) { line in
                            ChoiceChip(
                                label: line.name(in: language), color: line.fill.color,
                                isSelected: alert.lineIds?.contains(line.id) == true
                            ) {
                                setLines(StationAlert.toggle(line.id, in: alert.lineIds, of: lines.map(\.id)))
                            }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("station-alerts-lines")
                }
                VStack(alignment: .leading, spacing: Spacing[2]) {
                    group(Localized.string("stationAlerts.daysHint")) {
                        ChoiceChip(label: Localized.string("stationAlerts.always"), isSelected: alert.dayTypes == nil) {
                            if alert.dayTypes != nil { setDays(nil) }
                        }
                        ForEach(DayType.allCases, id: \.self) { day in
                            ChoiceChip(
                                label: Localized.string("serviceStatus.dayType.\(day.rawValue)"),
                                isSelected: alert.dayTypes?.contains(day) == true
                            ) {
                                setDays(StationAlert.toggle(day, in: alert.dayTypes, of: DayType.allCases))
                            }
                        }
                    }
                    Text(Localized.string("stationAlerts.nightHint"))
                        .font(.heebo(13))
                        .foregroundStyle(theme.colors.label)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("station-alerts-days")
            }
        }
        .padding(Spacing[4])
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.colors.tertiaryBackground, in: .rect(cornerRadius: 14, style: .continuous))
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("station-alerts-card")
    }

    /// A choice under a line across the card: its name, then its options as chips that wrap
    private func group(_ hint: String, @ViewBuilder chips: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Spacing[2]) {
            Rectangle().fill(theme.colors.separator).frame(height: 1 / 3)
            Text(hint)
                .font(.heebo(14, weight: .semibold))
                .foregroundStyle(theme.colors.label)
                .padding(.top, Spacing[1])
            WrappingRow(spacing: Spacing[2]) { chips() }
        }
    }
}

/// One option: a pill, filled while chosen, with the line's colour as a dot when it is a line
private struct ChoiceChip: View {
    let label: String
    var color: Color?
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let color {
                    Circle().fill(color).frame(width: 10, height: 10)
                        .overlay { Circle().strokeBorder(.white.opacity(isSelected ? 0.9 : 0), lineWidth: 1) }
                        .accessibilityHidden(true)
                }
                Text(label)
                    .font(.heebo(14, weight: .medium))
                    .foregroundStyle(isSelected ? Color.white : theme.colors.text.color)
                    .lineLimit(1)
            }
            .padding(.horizontal, Spacing[3])
            .padding(.vertical, 6)
            .background(
                isSelected ? theme.colors.primary.color : theme.colors.inputPlaceholderBackground.color, in: .capsule
            )
            // On a raised dark sheet the chip's grey is the card's own
            .overlay { Capsule().strokeBorder(theme.colors.separator.color.opacity(isSelected ? 0 : 1), lineWidth: 0.5) }
            .contentShape(.capsule)
        }
        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.7))
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("station-alerts-chip\(isSelected ? "-selected" : "")")
    }
}

#if DEBUG
#Preview("Station alerts card") {
    ScrollView {
        VStack(spacing: Spacing[4]) {
            StationAlertsCardContent(alert: nil, lines: [], isOn: false)
            StationAlertsCardContent(
                alert: StationAlert(stationId: "3700", lineIds: ["1"], dayTypes: [.weekday]),
                lines: RailLines.callingOnAnyDay(at: "3700"), isOn: true, isDenied: true)
        }
        .padding(Spacing[4])
    }
    .appLanguage(.english)
}
#endif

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
    @State private var showsLimit = false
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
        .stationLimitAlert(isPresented: $showsLimit)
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
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: Binding(get: { isOn }, set: { setOn($0) })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Localized.string("stationAlerts.toggle"))
                        .font(.heebo(16, weight: .semibold))
                        .foregroundStyle(theme.colors.text)
                    Text(Localized.string("stationAlerts.cardDescription"))
                        .font(.heebo(14))
                        .foregroundStyle(theme.colors.label)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(Color(uiColor: .systemGreen))
            .padding(.horizontal, Spacing[4])
            .padding(.vertical, 14)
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
                                .font(.heebo(14))
                                .foregroundStyle(theme.colors.error)
                            Text(Localized.string("stationAlerts.openSettings"))
                                .font(.heebo(14, weight: .semibold))
                                .foregroundStyle(theme.colors.link)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(Spacing[3])
                    .background(
                        theme.colors.error.color.opacity(0.09), in: .rect(cornerRadius: 10, style: .continuous)
                    )
                    .contentShape(.rect(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(PressedOpacityButtonStyle(opacity: 0.7))
                .padding(.horizontal, Spacing[4])
                .padding(.bottom, Spacing[3])
            }

            if let alert {
                if lines.count > 1 {
                    sectionDivider
                    linesSection(alert)
                }
                sectionDivider
                daysSection(alert)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.colors.tertiaryBackground, in: shape)
        .clipShape(shape)
        .animation(.snappy(duration: 0.25), value: alert != nil)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("station-alerts-card")
    }

    private var sectionDivider: some View {
        Rectangle()
            .fill(theme.colors.separator)
            .frame(height: 1 / 3)
            .accessibilityHidden(true)
    }

    private func linesSection(_ alert: StationAlert) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Localized.string("stationAlerts.linesHint"))
                .font(.heebo(13, weight: .semibold))
                .foregroundStyle(theme.colors.label)
                .padding(.horizontal, Spacing[4])
                .padding(.top, Spacing[3])
                .padding(.bottom, 2)

            AlertLineRow(
                label: Localized.string("stationAlerts.allLines"),
                color: nil,
                isSelected: alert.lineIds == nil,
                identifier: "station-alerts-all-lines"
            ) {
                if alert.lineIds != nil { setLines(nil) }
            }

            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                Rectangle()
                    .fill(theme.colors.separator)
                    .frame(height: 1 / 3)
                    .padding(.leading, index == 0 ? Spacing[4] : Spacing[4] + 4 + Spacing[3])
                    .accessibilityHidden(true)

                AlertLineRow(
                    label: line.name(in: language),
                    color: line.fill.color,
                    isSelected: alert.lineIds?.contains(line.id) == true,
                    identifier: "station-alerts-line-\(line.id)"
                ) {
                    setLines(StationAlert.toggle(line.id, in: alert.lineIds, of: lines.map(\.id)))
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("station-alerts-lines")
    }

    private func daysSection(_ alert: StationAlert) -> some View {
        let current = DaySchedule(dayTypes: alert.dayTypes)
        let selection = Binding<DaySchedule>(
            get: { current },
            // Against what is saved, so a schedule shown as its nearest choice (night only) can still be replaced
            set: { next in
                if next.dayTypes != alert.dayTypes { setDays(next.dayTypes) }
            }
        )
        return VStack(alignment: .leading, spacing: Spacing[2]) {
            Text(Localized.string("stationAlerts.daysHint"))
                .font(.heebo(13, weight: .semibold))
                .foregroundStyle(theme.colors.label)

            Picker(Localized.string("stationAlerts.daysHint"), selection: selection) {
                Text(Localized.string("stationAlerts.always")).tag(DaySchedule.always)
                Text(Localized.string("serviceStatus.dayType.weekday")).tag(DaySchedule.weekday)
                Text(Localized.string("serviceStatus.dayType.weekend")).tag(DaySchedule.weekend)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(.horizontal, Spacing[4])
        .padding(.top, Spacing[3])
        .padding(.bottom, Spacing[4])
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("station-alerts-days")
    }
}

/// The three mutually exclusive schedules offered for station alerts
private enum DaySchedule: Hashable {
    case always, weekday, weekend

    init(dayTypes: [DayType]?) {
        guard let dayTypes, !dayTypes.isEmpty else {
            self = .always
            return
        }
        let hasWeekday = StationAlert.isChosen(.weekday, in: dayTypes)
        let hasWeekend = StationAlert.isChosen(.weekend, in: dayTypes)
        switch (hasWeekday, hasWeekend) {
        case (true, false): self = .weekday
        case (false, true): self = .weekend
        default: self = .always
        }
    }

    var dayTypes: [DayType]? {
        switch self {
        case .always: nil
        case .weekday: [.weekday, .night]
        case .weekend: [.weekend]
        }
    }
}

/// One selectable row in the lines list: the line's colour bar, its name, and a trailing checkmark when chosen
private struct AlertLineRow: View {
    let label: String
    var color: Color?
    let isSelected: Bool
    let identifier: String
    let action: () -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing[3]) {
                if let color {
                    Capsule()
                        .fill(color)
                        .frame(width: 4, height: 20)
                        .accessibilityHidden(true)
                }
                Text(label)
                    .font(.heebo(15, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(theme.colors.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.colors.accentText)
                    .opacity(isSelected ? 1 : 0)
                    .scaleEffect(isSelected ? 1 : 0.65)
                    .animation(.snappy(duration: 0.2), value: isSelected)
                    .frame(width: 20)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing[4])
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(StatusRowButtonStyle())
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("\(identifier)\(isSelected ? "-selected" : "")")
    }
}

#if DEBUG
#Preview("Station alerts card") {
    ScrollView {
        VStack(spacing: Spacing[4]) {
            StationAlertsCardContent(alert: nil, lines: [], isOn: false)
            StationAlertsCardContent(
                alert: StationAlert(stationId: "3700", lineIds: ["2"], dayTypes: [.weekday, .night]),
                lines: Array(RailLines.callingOnAnyDay(at: "3700").prefix(3)), isOn: true)
            StationAlertsCardContent(
                alert: StationAlert(stationId: "3700", lineIds: nil, dayTypes: nil),
                lines: Array(RailLines.callingOnAnyDay(at: "3700").prefix(3)), isOn: true, isDenied: true)
        }
        .padding(Spacing[4])
    }
    .background(AppTheme.default.colors.background)
    .appLanguage(.hebrew)
}
#endif

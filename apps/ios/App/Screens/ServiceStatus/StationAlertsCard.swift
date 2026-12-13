import BetterRailKit
import BetterRailUI
import SwiftUI

/// `use-station-alert.ts`: following a station: whether it's followed, and turning that on (asking for the
/// notification permission first) or off, or narrowing it to some lines and days.
@MainActor
struct StationAlertActions {
    let stationId: String
    let source: String
    let environment: AppEnvironment

    var alert: StationAlert? { environment.settings.settings.stationAlerts.alert(for: stationId) }

    /// Follows the station on every line once notifications are allowed; false when they aren't
    func turnOn() async -> Bool {
        guard await environment.pushSubscriptions.ensurePermission(source: "station_alerts") else { return false }
        environment.telemetry.track("station_alert_enabled", ["stationId": stationId, "source": source])
        try? environment.settings.update { $0.stationAlerts.setStationAlert(stationId) }
        return true
    }

    func turnOff() {
        environment.telemetry.track("station_alert_disabled", ["stationId": stationId, "source": source])
        try? environment.settings.update { $0.stationAlerts.removeStationAlert(stationId) }
    }

    func setLines(_ lineIds: [String]?) {
        environment.telemetry.track(
            "station_alert_lines_changed", ["stationId": stationId, "lines": lineIds?.joined(separator: ",") ?? "all"])
        try? environment.settings.update { $0.stationAlerts.setStationAlert(stationId, lineIds: .some(lineIds)) }
    }

    func setDays(_ dayTypes: [DayType]?) {
        environment.telemetry.track(
            "station_alert_days_changed",
            ["stationId": stationId, "days": dayTypes?.map(\.rawValue).joined(separator: ",") ?? "always"])
        try? environment.settings.update { $0.stationAlerts.setStationAlert(stationId, dayTypes: .some(dayTypes)) }
    }
}

/// `station-alerts-card.tsx`: a switch, and once on, whether every line calling there counts or only some, and
/// whether always or only on some of the timetable's days. The server watches the station from then on and pushes
/// when its status changes.
struct StationAlertsCard: View {
    let stationId: String
    /// Where the card is shown, for the analytics
    var source = "station_card"

    @Environment(AppEnvironment.self) private var environment
    /// On while the permission dialog is up, so the switch doesn't snap back under it
    @State private var turningOn = false
    @State private var showsDenied = false
    @State private var taps = 0

    var body: some View {
        let actions = StationAlertActions(stationId: stationId, source: source, environment: environment)
        StationAlertsCardContent(
            alert: actions.alert, lines: environment.railLines.alertLines(for: stationId),
            permission: environment.pushSubscriptions.permission, turningOn: turningOn,
            onToggle: { on in
                taps += 1
                if !on { return actions.turnOff() }
                turningOn = true
                Task {
                    if await !actions.turnOn() { showsDenied = true }
                    turningOn = false
                }
            },
            onLines: { taps += 1; actions.setLines($0) }, onDays: { taps += 1; actions.setDays($0) })
            .haptic(.impactLight, trigger: taps)
            .notificationsDeniedAlert(
                isPresented: $showsDenied, title: "stationAlerts.cardTitle", message: "stationAlerts.permissionDenied")
    }
}

struct StationAlertsCardContent: View {
    let alert: StationAlert?
    let lines: [RailLine]
    let permission: PushPermission?
    var turningOn = false
    let onToggle: (Bool) -> Void
    let onLines: ([String]?) -> Void
    let onDays: ([DayType]?) -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing[3]) {
            Toggle(
                isOn: Binding(get: { alert != nil || turningOn }, set: onToggle)
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Localized.string("stationAlerts.toggle")).font(.heebo(17, weight: .semibold))
                    Text(Localized.string("stationAlerts.cardDescription")).font(.heebo(14))
                        .foregroundStyle(theme.colors.label)
                }
            }
            .tint(Color(uiColor: .systemGreen))
            .accessibilityIdentifier("station-alerts-switch")

            if alert != nil, let permission, permission != .granted {
                Button { PushSubscriptions.openSettings() } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Localized.string("stationAlerts.permissionDenied")).font(.heebo(14))
                            .foregroundStyle(theme.colors.text)
                        Text(Localized.string("stationAlerts.openSettings")).font(.heebo(14, weight: .semibold))
                            .foregroundStyle(theme.colors.link)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Spacing[3])
                    .background(StatusColors.fill(.minorDelays).color.opacity(0.14), in: .rect(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }

            if let alert, !lines.isEmpty {
                choiceGroup(hint: Localized.string("stationAlerts.linesHint")) {
                    ChoiceChip(
                        label: Localized.string("stationAlerts.allLines"), isSelected: alert.lineIds == nil,
                        identifier: "station-alerts-all-lines"
                    ) { if alert.lineIds != nil { onLines(nil) } }
                    ForEach(lines) { line in
                        ChoiceChip(
                            label: line.name[language], color: DynamicColor.hex(line.color),
                            isSelected: alert.lineIds?.contains(line.id) == true,
                            identifier: "station-alerts-line-\(line.id)"
                        ) { onLines(RailLines.toggleChoice(alert.lineIds, line.id, all: lines.map(\.id))) }
                    }
                }
                .accessibilityIdentifier("station-alerts-lines")
            }

            if let alert {
                choiceGroup(hint: Localized.string("stationAlerts.daysHint")) {
                    ChoiceChip(
                        label: Localized.string("stationAlerts.always"), isSelected: alert.dayTypes == nil,
                        identifier: "station-alerts-always"
                    ) { if alert.dayTypes != nil { onDays(nil) } }
                    ForEach(DayType.allCases, id: \.self) { day in
                        ChoiceChip(
                            label: StatusText.dayTypeLabel(day), isSelected: alert.dayTypes?.contains(day) == true,
                            identifier: "station-alerts-day-\(day.rawValue)"
                        ) { onDays(RailLines.toggleChoice(alert.dayTypes, day, all: DayType.allCases)) }
                    }
                }
                Text(Localized.string("stationAlerts.nightHint")).font(.heebo(13)).foregroundStyle(theme.colors.label)
                    .accessibilityIdentifier("station-alerts-days")
            }
        }
        .padding(Spacing[4])
        .background(theme.colors.tertiaryBackground, in: .rect(cornerRadius: 14, style: .continuous))
        .accessibilityIdentifier("station-alerts-card")
    }

    private func choiceGroup(hint: String, @ViewBuilder chips: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Spacing[2]) {
            Text(hint).font(.heebo(14, weight: .semibold)).foregroundStyle(theme.colors.label)
            GlassEffectContainer {
                FlowLayout(spacing: Spacing[2]) { chips() }
            }
        }
    }
}

/// One option: a pill, filled while chosen, with the line's colour as a dot when it's a line
struct ChoiceChip: View {
    let label: String
    var color: DynamicColor?
    let isSelected: Bool
    let identifier: String
    let action: () -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let color { Circle().fill(color).frame(width: 8, height: 8) }
                Text(label)
                    .font(.heebo(14, weight: .medium))
                    .foregroundStyle(isSelected ? Color.white : theme.colors.text.color)
                    .lineLimit(1)
            }
            .frame(height: 32)
        }
        .buttonStyle(.glassChip(isSelected ? .primary : .default))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("\(identifier)\(isSelected ? "-selected" : "")")
    }
}

extension View {
    /// RN's `ensure` refusal: notifications are off for the app, with a way to iOS Settings
    func notificationsDeniedAlert(isPresented: Binding<Bool>, title: String, message: String) -> some View {
        alert(Localized.string(title), isPresented: isPresented) {
            Button(Localized.string("common.cancel"), role: .cancel) {}
            Button(Localized.string("stationAlerts.openSettings")) { PushSubscriptions.openSettings() }
        } message: {
            Text(Localized.string(message))
        }
    }
}

#Preview("Station alerts") {
    StationAlertsCardContent(
        alert: StationAlert(stationId: "3700", lineIds: ["1"]), lines: RailLines.bundled.alertLines(for: "3700"),
        permission: .denied, onToggle: { _ in }, onLines: { _ in }, onDays: { _ in })
        .padding()
        .appLanguage(.hebrew)
}

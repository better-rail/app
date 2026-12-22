import BetterRailKit
import BetterRailUI
import SwiftUI

/// Summary of a station's active alert filters: the lines alerted on (every calling line when watching all, for the
/// leading line-color bars) and localized schedule label. Shared by the hub and compact station card.
struct StationAlertSummary {
    let selectedLines: [RailLine]
    let linesLabel: String
    let scheduleLabel: String
    private let isAlways: Bool

    init(alert: StationAlert, language: AppLanguage) {
        let calling = RailLines.callingOnAnyDay(at: alert.stationId)
        if let ids = alert.lineIds {
            selectedLines = calling.filter { ids.contains($0.id) }
            if selectedLines.count == 1, let only = selectedLines.first {
                linesLabel = only.name(in: language)
            } else if ids.count == 1 {
                linesLabel = Localized.string("stationAlerts.oneLine")
            } else {
                linesLabel = Localized.string("stationAlerts.someLines", ids.count)
            }
        } else {
            selectedLines = calling
            linesLabel = Localized.string("stationAlerts.allLines")
        }

        let schedule = StationAlertDaySchedule(dayTypes: alert.dayTypes)
        isAlways = schedule == .always
        scheduleLabel =
            switch schedule {
            case .always: NativeStrings.string("stationAlerts.everyDay")
            case .weekday: Localized.string("serviceStatus.dayType.weekday")
            case .weekend: Localized.string("serviceStatus.dayType.weekend")
            }
    }

    /// The lines, plus the schedule only when limited ("Every day" is the default)
    var label: String { isAlways ? linesLabel : "\(linesLabel) · \(scheduleLabel)" }
    var accessibilityText: String { "\(linesLabel), \(scheduleLabel)" }
}

/// Leading indicator for station alert rows: vertical official line-color bars for the lines alerted on, a slashed
/// bell when paused, or a bell when off or the station has no known lines. Replaces circular station photos.
struct StationAlertLeadingIndicator: View {
    let selectedLines: [RailLine]
    var isActive = true
    var isPaused = false

    @Environment(\.appTheme) private var theme

    var body: some View {
        ZStack {
            if isPaused {
                Circle()
                    .fill(theme.colors.error.color.opacity(0.14))
                    .frame(width: 34, height: 34)
                Image(systemName: "bell.slash.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.colors.error)
            } else if isActive && !selectedLines.isEmpty {
                let shown = Array(selectedLines.prefix(4))
                let barWidth: CGFloat = shown.count == 1 ? 5 : 4
                let barHeight: CGFloat = shown.count == 1 ? 24 : 20
                HStack(spacing: 3) {
                    ForEach(shown) { line in
                        Capsule()
                            .fill(line.fill.color)
                            .frame(width: barWidth, height: barHeight)
                    }
                }
            } else if isActive {
                Circle()
                    .fill(theme.colors.primary.color.opacity(0.14))
                    .frame(width: 34, height: 34)
                Image(systemName: "bell.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.colors.primary)
            } else {
                Circle()
                    .fill(theme.colors.inputPlaceholderBackground.color)
                    .frame(width: 34, height: 34)
                Image(systemName: "bell")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(theme.colors.label)
            }
        }
        .frame(width: 36, height: 36)
        .accessibilityHidden(true)
    }
}

/// Compact 1-line status row for permission, sync error, or offline banners inside a native List or Form.
struct CompactAlertStatusRow: View {
    let label: String
    let systemImage: String
    var isError = true
    var actionTitle: String?
    var action: (() -> Void)?

    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: Spacing[3]) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isError ? theme.colors.error : theme.colors.label)
                .accessibilityHidden(true)
            Text(label)
                .font(.heebo(15, weight: .medium))
                .foregroundStyle(isError ? theme.colors.error : theme.colors.label)
                .lineLimit(1)
            Spacer()
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.heebo(14, weight: .semibold))
                    .foregroundStyle(theme.colors.link)
                    .buttonStyle(.borderless)
            }
        }
    }
}

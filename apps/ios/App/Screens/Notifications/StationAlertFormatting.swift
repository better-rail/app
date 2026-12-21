import BetterRailKit
import BetterRailUI
import SwiftUI

/// Summary of a station's active alert filters: the selected lines (for color dots and a single line's actual name)
/// and the localized schedule label. Shared by the notifications hub and the compact station card.
struct StationAlertSummary {
    let selectedLines: [RailLine]
    let linesLabel: String
    let scheduleLabel: String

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
            selectedLines = []
            linesLabel = Localized.string("stationAlerts.allLines")
        }

        let schedule = StationAlertDaySchedule(dayTypes: alert.dayTypes)
        scheduleLabel =
            switch schedule {
            case .always: Localized.string("stationAlerts.always")
            case .weekday: Localized.string("serviceStatus.dayType.weekday")
            case .weekend: Localized.string("serviceStatus.dayType.weekend")
            }
    }

    var accessibilityText: String { "\(linesLabel), \(scheduleLabel)" }
}

/// Compact inline summary showing chosen line color dots (when filtered), line label, and schedule.
struct StationAlertSummaryLabel: View {
    let summary: StationAlertSummary
    var fontSize: CGFloat = 14

    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            if !summary.selectedLines.isEmpty {
                HStack(spacing: 3) {
                    ForEach(Array(summary.selectedLines.prefix(4))) { line in
                        Circle()
                            .fill(line.fill.color)
                            .frame(width: 7, height: 7)
                    }
                }
                .accessibilityHidden(true)
            }
            Text("\(summary.linesLabel) · \(summary.scheduleLabel)")
                .font(.heebo(fontSize))
                .foregroundStyle(theme.colors.label)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }
}

/// Shared circular station avatar used across the hub and sheets.
struct StationAlertAvatar: View {
    let stationId: String
    var size: CGFloat = 40

    @Environment(\.appTheme) private var theme

    var body: some View {
        StationPhoto(stationId: stationId)
            .frame(width: size, height: size)
            .background(theme.colors.inputPlaceholderBackground, in: .circle)
            .clipShape(.circle)
            .accessibilityHidden(true)
    }
}

/// Reusable warning banner shown when alerts are saved while system notifications are disabled.
struct StationAlertsPausedBanner: View {
    let title: String
    let message: String
    let buttonTitle: String
    let action: () -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing[3]) {
            HStack(alignment: .top, spacing: Spacing[3]) {
                Image(systemName: "bell.slash.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(theme.colors.error)
                    .frame(width: 24, height: 24)
                    .padding(.top, 1)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.heebo(16, weight: .semibold))
                        .foregroundStyle(theme.colors.error)
                    Text(message)
                        .font(.heebo(14))
                        .foregroundStyle(theme.colors.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(buttonTitle, action: action)
                .buttonStyle(.themedGlass(.primary, size: .small))
                .accessibilityIdentifier("station-alerts-enable")
        }
        .padding(Spacing[4])
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            theme.colors.error.color.opacity(0.09),
            in: .rect(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(theme.colors.error.color.opacity(0.28), lineWidth: 1)
        }
    }
}

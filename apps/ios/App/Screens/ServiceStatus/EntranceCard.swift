import BetterRailKit
import BetterRailUI
import SwiftUI

/// `components/entrance-card.tsx`: one entrance of the station: whether it is open and until when, the gates' hours
/// with today's row picked out (so a "Closed" on another day's row doesn't read as now), and what is there. The ticket
/// office's and the customer-service desk's hours are left off.
struct EntranceCard: View {
    let entrance: StationEntrance
    /// Israel's wall clock now, for whether the entrance is open
    let clock: WallClock

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language

    var body: some View {
        let text = ServiceStatusText(language: language, stations: Stations([]))
        let state = entrance.openState(at: clock)
        let rows = entrance.hours(of: .entrance)
        VStack(alignment: .leading, spacing: Spacing[3]) {
            // The badge drops under the name when the two don't fit side by side
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing[3]) {
                    name.frame(maxWidth: .infinity, alignment: .leading)
                    badge(state, text: text)
                }
                VStack(alignment: .leading, spacing: Spacing[1]) {
                    name
                    badge(state, text: text)
                }
            }
            if let address = entrance.address, !address.isEmpty, address != entrance.name {
                Text(address).font(.heebo(14)).foregroundStyle(theme.colors.label)
            }
            if !rows.isEmpty {
                VStack(spacing: Spacing[1]) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        let isToday = row.days.contains(clock.day)
                        HStack(alignment: .firstTextBaseline, spacing: Spacing[3]) {
                            Text(text.dayRangeLabel(row))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(text.hoursLabel(row))
                                .monospacedDigit()
                                .multilineTextAlignment(.trailing)
                        }
                        .font(.heebo(14, weight: isToday ? .bold : .regular))
                        .foregroundStyle(isToday ? theme.colors.text : theme.colors.label)
                    }
                }
            }
            if let elevators = entrance.inactiveElevators, !elevators.isEmpty {
                Text(verbatim: "\(Localized.string("serviceStatus.station.elevatorsOut")): \(elevators)")
                    .font(.heebo(14))
                    .foregroundStyle(theme.colors.error)
            }
            if !entrance.services.isEmpty {
                WrappingRow(spacing: Spacing[2]) {
                    ForEach(entrance.services, id: \.self) { service in
                        Text(service)
                            .font(.heebo(13))
                            .foregroundStyle(theme.colors.text)
                            .padding(.horizontal, Spacing[3])
                            .padding(.vertical, Spacing[1])
                            .background(theme.colors.inputPlaceholderBackground, in: .capsule)
                            // On a raised dark sheet the chip's grey is the card's own
                            .overlay { Capsule().strokeBorder(theme.colors.separator, lineWidth: 0.5) }
                    }
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(Spacing[4])
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.colors.tertiaryBackground, in: .rect(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("station-entrance-\(entrance.id)")
    }

    private var name: some View {
        Text(entrance.name).font(.heebo(17, weight: .bold)).foregroundStyle(theme.colors.text)
    }

    /// Open (green), closing soon (orange) or closed (red), as a dot and a few words
    @ViewBuilder private func badge(_ state: OpenState, text: ServiceStatusText) -> some View {
        if let badge = state.badge(at: clock), let label = text.openBadgeText(state, at: clock) {
            OpenBadgeLabel(badge: badge, text: label)
        }
    }
}

/// An open state as a dot and a few words in its colour
struct OpenBadgeLabel: View {
    let badge: OpenBadge
    let text: String

    @Environment(\.appTheme) private var theme

    var body: some View {
        let color: Color =
            switch badge {
            case .open: theme.colors.success.color
            case .closingSoon: .orange
            case .closed: theme.colors.destroy.color
            }
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(text).font(.heebo(14, weight: .medium)).foregroundStyle(color).lineLimit(1)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityIdentifier("station-entrance-badge-\(badge.rawValue)")
    }
}

#if DEBUG
#Preview("Entrances") {
    ScrollView {
        VStack(spacing: Spacing[3]) {
            ForEach(StatusFixtures.stationInfo.entrances) { EntranceCard(entrance: $0, clock: WallClock(day: 2, minutes: 600)) }
        }
        .padding(Spacing[4])
    }
    .appLanguage(.english)
}
#endif

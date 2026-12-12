import BetterRailKit
import BetterRailUI
import SwiftUI

/// `settings-live-screen.tsx`: Better Rail Live. The auto-start rides (or how to add one), then the alarm sound.
struct LiveSettingsScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router

    var body: some View {
        // A one-time ride whose train left is done: hidden right away, and dropped from the store on open
        let now = Date.now
        LiveSettingsContent(
            rides: environment.recurringRides.rides.filter { !$0.isPastOneTimeRide(at: now) },
            stations: environment.stations,
            showsAlarmSound: !ProcessInfo.processInfo.isiOSAppOnMac,
            edit: { router.open(.recurringRide(RecurringRideParams(rideId: $0.id))) },
            setEnabled: { ride, enabled in try? environment.recurringRides.setEnabled(id: ride.id, enabled) },
            openAlarmSound: { router.open(.settings(.alarmSound)) }
        )
        .legacyOpaqueNavigationBar(title: Localized.string("settings.live"))
        .onAppear { _ = try? environment.recurringRides.pruneExpired() }
    }
}

struct LiveSettingsContent: View {
    let rides: [RecurringRide]
    let stations: Stations
    var showsAlarmSound = true
    var edit: (RecurringRide) -> Void = { _ in }
    var setEnabled: (RecurringRide, Bool) -> Void = { _, _ in }
    var openAlarmSound: () -> Void = {}

    @Environment(\.appTheme) private var theme

    var body: some View {
        SettingsPage {
            SettingsGroupTitle(text: Localized.string("recurringRides.settingsTitle"), bottomPadding: Spacing[2])
            if rides.isEmpty {
                RecurringRidesEmptyState()
            } else {
                ForEach(rides) { ride in
                    RecurringRideCard(
                        ride: ride, stations: stations, edit: { edit(ride) },
                        setEnabled: { setEnabled(ride, $0) })
                }
                Text(Localized.string("recurringRides.settingsDescription"))
                    .font(.heebo(13))
                    .foregroundStyle(theme.colors.text)
                    .opacity(0.6)
                    .padding(.horizontal, Spacing[3])
                    .padding(.top, -Spacing[2])
                    .padding(.bottom, Spacing[4])
            }

            if showsAlarmSound {
                SettingsGroup {
                    SettingRow(
                        title: Localized.string("alarmSound.settingsRow"), icon: .alarmSound, isFirst: true, trailing: .chevron,
                        identifier: "settings-alarm-sound", action: openAlarmSound)
                }
                .padding(.top, Spacing[4])
            }
        }
    }
}

/// A faded outline of a ride card, then how to add one
private struct RecurringRidesEmptyState: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            ghostCard
                .padding(.bottom, Spacing[5])
            Text(Localized.string("recurringRides.emptyTitle"))
                .font(theme.subheadingFont(size: 18, weight: .bold))
                .foregroundStyle(theme.colors.text)
                .multilineTextAlignment(.center)
                .padding(.bottom, Spacing[2])
            Text(Localized.string("recurringRides.emptyBody"))
                // RN's 21pt line height, about Heebo's own
                .font(.heebo(15))
                .foregroundStyle(theme.colors.text)
                .opacity(0.6)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Spacing[2])
        .padding(.horizontal, Spacing[3])
        .accessibilityIdentifier("recurring-rides-empty")
    }

    private var ghostCard: some View {
        let label = theme.colors.label
        return VStack(alignment: .leading, spacing: Spacing[3]) {
            HStack(alignment: .top, spacing: Spacing[3]) {
                VStack(alignment: .leading, spacing: 7) {
                    GeometryReader { proxy in
                        VStack(alignment: .leading, spacing: 7) {
                            bar(width: proxy.size.width * 0.62, height: 14)
                            bar(width: proxy.size.width * 0.44, height: 11)
                        }
                    }
                    .frame(height: 14 + 7 + 11)
                }
                Capsule().fill(label).opacity(0.35).frame(width: 51, height: 31)
            }
            GeometryReader { proxy in bar(width: proxy.size.width * 0.34, height: 30) }
                .frame(height: 30)
                .padding(.top, Spacing[2])
            HStack(spacing: 6) {
                ForEach(RecurringRideFormat.weekdays, id: \.self) { day in
                    Capsule()
                        .fill(day < 5 ? theme.colors.primary : label)
                        .opacity(day < 5 ? 0.9 : 0.25)
                        .frame(width: 14, height: 8)
                }
            }
        }
        .padding(14)
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(label, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        }
        .opacity(0.45)
        .accessibilityHidden(true)
    }

    private func bar(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 6).fill(theme.colors.label).opacity(0.5).frame(width: width, height: height)
    }
}

/// Like an alarm: tapping the card edits the ride, the switch pauses it. Styled after the schedule widget: the origin's
/// photo under a dark overlay.
private struct RecurringRideCard: View {
    let ride: RecurringRide
    let stations: Stations
    let edit: () -> Void
    let setEnabled: @MainActor (Bool) -> Void

    @Environment(\.appLanguage) private var language
    @Environment(\.uses12HourClock) private var uses12HourClock
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Button(action: edit) {
            VStack(alignment: .leading, spacing: Spacing[4]) {
                header
                footer.opacity(ride.enabled ? 1 : 0.5)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    Color(red: 0x16 / 255, green: 0x18 / 255, blue: 0x1D / 255)
                    StationPhoto(stationId: ride.originId, showsPlaceholder: false)
                    Color.black.opacity(ride.enabled ? 0.7 : 0.85)
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.white.opacity(0.12), lineWidth: 1) }
            .contentShape(shape)
        }
        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.85))
        .accessibilityHint(Localized.string("recurringRides.editHint"))
        .accessibilityIdentifier("recurring-ride-\(ride.id)")
        .overlay(alignment: .topTrailing) { enabledToggle.padding(14) }
        .padding(.bottom, Spacing[4])
    }

    private var enabledToggle: some View {
        Toggle(Localized.string("recurringRides.settingsTitle"), isOn: Binding(get: { ride.enabled }, set: setEnabled))
            .labelsHidden()
            .tint(Color(uiColor: .systemGreen))
            .accessibilityIdentifier("recurring-ride-\(ride.id)-\(ride.enabled ? "on" : "off")")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: Spacing[3]) {
            VStack(alignment: .leading, spacing: 2) {
                Text(stations.name(of: ride.originId, in: language) ?? "")
                    .font(.heebo(17, weight: .bold))
                    .lineLimit(2)
                    .textShadow()
                HStack(spacing: 5) {
                    Image(systemName: "arrow.left")
                        .resizable()
                        .scaledToFit()
                        .fontWeight(.bold)
                        .frame(width: 9, height: 9)
                        .foregroundStyle(.black)
                        .scaleEffect(x: layoutDirection == .rightToLeft ? 1 : -1)
                        .frame(width: 16, height: 16)
                        .background(.white, in: .circle)
                        .accessibilityHidden(true)
                    Text(stations.name(of: ride.destinationId, in: language) ?? "")
                        .font(.heebo(14.5, weight: .semibold))
                        .lineLimit(2)
                        .textShadow()
                }
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(ride.enabled ? 1 : 0.5)

            // Holds the switch's place; the switch itself sits over the card, outside its button
            enabledToggle.hidden().accessibilityHidden(true)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Localized.string("routes.departure"))
                .font(.heebo(11, weight: .bold))
                .tracking(0.5)
                .textCase(.uppercase)
                .foregroundStyle(Color(red: 1, green: 0x99 / 255, blue: 0x99 / 255))
                .textShadow()
            Text(ClockFormat.clockTime(ride.departureTime, use12Hour: uses12HourClock) ?? ride.departureTime)
                .font(.heebo(34, weight: .bold))
                .foregroundStyle(.white)
                .frame(height: 40)
                .textShadow()
            HStack(spacing: 6) {
                if let date = ride.date, !date.isEmpty {
                    metaText(RecurringRideFormat.rideDateShort(date, language: language))
                        .accessibilityLabel(RecurringRideFormat.rideDateLabel(date, language: language))
                } else {
                    HStack(spacing: 5) {
                        ForEach(RecurringRideFormat.weekdays, id: \.self) { day in
                            Text(RecurringRideFormat.weekdayName(day, language: language))
                                .font(.heebo(12, weight: .bold))
                                .foregroundStyle(.white.opacity(ride.days.contains(day) ? 1 : 0.3))
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        ride.days.map { RecurringRideFormat.weekdayFullName($0, language: language) }.joined(separator: ", "))
                }
                metaText("‧").accessibilityHidden(true)
                metaText(RecurringRideFormat.leadTimeLabel(ride.leadMinutes))
            }
        }
    }

    private func metaText(_ text: String) -> some View {
        Text(text)
            .font(.heebo(12, weight: .bold))
            .foregroundStyle(Color(red: 0xB6 / 255, green: 0xB9 / 255, blue: 0xBA / 255))
            .lineLimit(1)
            .textShadow()
    }
}

extension View {
    /// RN's text shadow on the photo cards: black at 90%, 1pt down and right, 3pt blur
    fileprivate func textShadow() -> some View {
        shadow(color: .black.opacity(0.9), radius: 1.5, x: 1, y: 1)
    }
}

#if DEBUG
#Preview("Live") {
    let stations = (try? Stations.bundled.get()) ?? Stations([])
    NavigationStack {
        LiveSettingsContent(
            rides: [
                RecurringRide(
                    id: "a", originId: 3700, destinationId: 680, departureTime: "07:45", days: [0, 1, 2, 3, 4],
                    leadMinutes: 15, mode: .auto),
                RecurringRide(
                    id: "b", originId: 2300, destinationId: 3700, departureTime: "18:10", days: [], date: "2026-12-20",
                    leadMinutes: 60, mode: .auto, enabled: false),
            ], stations: stations
        )
        .legacyOpaqueNavigationBar(title: "Better Rail Live")
    }
    .appLanguage(.hebrew)
}

#Preview("Live, empty") {
    NavigationStack {
        LiveSettingsContent(rides: [], stations: Stations([])).legacyOpaqueNavigationBar(title: "Better Rail Live")
    }
    .appLanguage(.english)
}
#endif

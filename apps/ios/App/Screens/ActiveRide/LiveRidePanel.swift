import BetterRailKit
import BetterRailUI
import SwiftUI

/// `live-ride-sheet.tsx`: the ride's countdown and alarm time, the arrival alarm menu and the stop button, on a glass
/// panel along the bottom edge (RN's `BottomScreenSheet`).
struct LiveRidePanel<Alarm: View>: View {
    let progressText: String
    /// "Alarm at 08:12" while the arrival alarm is on
    let alarmText: String?
    /// The server hasn't returned the ride's id yet
    let isStarting: Bool
    let onStop: () -> Void
    @ViewBuilder let alarm: Alarm

    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: Spacing[3]) {
            VStack(alignment: .leading, spacing: 0) {
                Text(progressText)
                    .font(.heebo(20, weight: .bold))
                    .foregroundStyle(theme.colors.success)
                    .contentTransition(.numericText())
                if let alarmText {
                    Text(alarmText)
                        .font(.heebo(14))
                        .foregroundStyle(theme.colors.text)
                        .opacity(0.6)
                }
            }
            .maxFontScale(1.2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            GlassEffectContainer {
                HStack(spacing: Spacing[3]) {
                    if !isStarting { alarm }
                    StopRideButton(isStarting: isStarting, action: onStop)
                }
            }
        }
        .padding(.horizontal, 20)
        // RN: the panel is 60pt over the home indicator, and its content sits 9pt into it
        .frame(height: 69)
        .padding(.bottom, -9)
        .frame(maxWidth: .infinity)
        .background {
            Rectangle()
                .fill(.clear)
                .glassEffect(.regular, in: .rect)
                .overlay(alignment: .top) { Rectangle().fill(theme.colors.separator).frame(height: 1) }
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

/// The red glass stop button. While the ride starts it spins, and stays off for 5 seconds, so quick start and stop
/// taps don't race the request.
private struct StopRideButton: View {
    let isStarting: Bool
    let action: () -> Void

    @State private var isDisabled: Bool

    init(isStarting: Bool, action: @escaping () -> Void) {
        self.isStarting = isStarting
        self.action = action
        _isDisabled = State(initialValue: isStarting)
    }

    var body: some View {
        Button(action: action) {
            Group {
                if isStarting {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "stop.fill")
                        .resizable()
                        .frame(width: 17.5, height: 17.5)
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 42.5, height: 42.5)
            .glassEffect(.regular.tint(stopTint).interactive(), in: .circle)
        }
        .buttonStyle(.unstyled)
        .disabled(isDisabled)
        .accessibilityLabel(Localized.string("ride.stopRide"))
        .accessibilityIdentifier("stop-ride-button")
        .task(id: isStarting) {
            guard isStarting else {
                isDisabled = false
                return
            }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { isDisabled = false }
        }
    }

    // `useGlassTint("stop")`
    private var stopTint: Color {
        DynamicColor(light: .argb(0xFFFF_3B30), dark: .argb(0xFFFF_453A)).color
    }
}

/// `arrival-alarm-button.ios.tsx`: a glass menu that rings before the rider's stops: the lead time, the stops on a
/// route with a transfer, and turning it off. Orange while it's on.
struct ArrivalAlarmMenu: View {
    let alarm: ArrivalAlarm?
    /// The time of the stop that rings next
    let nextAlarmTime: String?
    let stopOptions: [ArrivalAlarmHelpers.StopOption]
    let stopTitle: (Int) -> String
    let onLeadMinutes: (Int) -> Void
    let onToggleStop: (Int) -> Void
    let onTurnOff: () -> Void

    var body: some View {
        let menu = Menu {
            Section(Localized.string("ride.alarmMenuTitle")) {
                ForEach(ArrivalAlarms.leadMinutes, id: \.self) { minutes in
                    Button {
                        onLeadMinutes(minutes)
                    } label: {
                        checkLabel(Localized.string("ride.alarmLeadOption", minutes), alarm?.leadMinutes == minutes)
                    }
                }
            }
            if !stopOptions.isEmpty {
                Section(Localized.string("ride.alarmStopsTitle")) {
                    ForEach(stopOptions, id: \.train) { option in
                        Button {
                            onToggleStop(option.train)
                        } label: {
                            checkLabel(stopTitle(option.train), option.checked)
                        }
                        .disabled(option.disabled)
                    }
                }
            }
            if alarm != nil {
                Button(Localized.string("ride.alarmTurnOff"), systemImage: "alarm", role: .destructive, action: onTurnOff)
                    .tint(.red)
            }
        } label: {
            Image(systemName: alarm != nil ? "alarm.fill" : "alarm")
                .font(.system(size: 18))
                // The glass style pads each side by 7pt, matching the 42.5pt stop button
                .frame(width: 28.5, height: 28.5)
        }
        // Keeps the turn-off button last, where iOS would otherwise flip it to the top of a menu opening upward
        .menuOrder(.fixed)
        .buttonBorderShape(.circle)
        .accessibilityLabel(Localized.string("ride.alarmButton"))
        .accessibilityValue(nextAlarmTime ?? "")
        .accessibilityIdentifier("arrival-alarm-button")

        if alarm != nil {
            menu.buttonStyle(.glassProminent).tint(.orange)
        } else {
            menu.buttonStyle(.glass)
        }
    }

    @ViewBuilder private func checkLabel(_ title: String, _ checked: Bool) -> some View {
        if checked {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }
}

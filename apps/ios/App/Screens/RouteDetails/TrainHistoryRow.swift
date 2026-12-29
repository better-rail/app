import BetterRailKit
import BetterRailUI
import SwiftUI

/// When a train usually arrives, or that it was cancelled every time, under the station where the rider gets off; a tap
/// opens how it did day by day (`TrainHistorySheet`). Nothing until a few days were recorded. RN has no such row; the
/// Android app's is `ui/history/TrainHistoryLine.kt`.
struct TrainHistoryRow: View {
    let train: Train
    /// The line goes on past it, to the train's later stops
    var runsOn = false

    /// Previews have none
    @Environment(AppEnvironment.self) private var environment: AppEnvironment?
    @Environment(\.appLanguage) private var language
    @Environment(\.appTheme) private var theme
    @State private var loaded: (key: TrainHistoryKey, history: TrainHistory)?
    @State private var isOpen = false
    @State private var taps = 0

    var body: some View {
        let key = TrainHistoryKey(train)
        // A container the task can run in while there is no row
        VStack(spacing: 0) {
            if let loaded, loaded.key == key, loaded.history.counted >= 2 {
                TrainHistoryRowContent(train: train, history: loaded.history, runsOn: runsOn) {
                    taps += 1
                    isOpen = true
                }
            }
        }
        .haptic(.impactLight, trigger: taps)
        .sheet(isPresented: $isOpen) {
            TrainHistorySheet(departure: train.departureTime, days: loaded?.history.days ?? [])
                .formSheet()
                // Dims the timeline and the start button's color, which the sheet's glass lets through behind the chart.
                // The system materials would hide them altogether.
                .background(theme.colors.modalBackground.color.opacity(0.6), ignoresSafeAreaEdges: .all)
                .appLanguage(language)
        }
        .task(id: key) { await observe(key) }
    }

    private func observe(_ key: TrainHistoryKey) async {
        #if DEBUG
        if environment == nil || UserDefaults.standard.bool(forKey: "SimulateTrainHistory") {
            loaded = (key, .simulated(key))
            return
        }
        #endif
        guard let environment else { return }
        let api = TrainHistoryAPI(client: environment.api)
        let observation = await environment.queryClient.observe(key, options: .trainHistory) {
            try await api.getHistory(key)
        }
        for await state in observation {
            if let history = state.data { loaded = (key, history) }
        }
    }
}

private struct TrainHistoryRowContent: View {
    let train: Train
    let history: TrainHistory
    let runsOn: Bool
    let onOpen: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock
    @Environment(\.isSplitDetail) private var isSplitDetail

    var body: some View {
        if let text {
            Button(action: onOpen) {
                // The station's columns, as one block with its row
                TimelineTrackRow {
                    if runsOn {
                        Rectangle().fill(RouteColors.line(.idle, theme: theme)).frame(width: TimelineGrid.line)
                    }
                } content: {
                    label(text).padding(.bottom, Spacing[2]).frame(minHeight: 44)
                }
                .contentShape(.rect)
            }
            .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
            .background {
                // The split layout's card has it
                if !isSplitDetail { Rectangle().fill(theme.colors.secondaryBackground) }
            }
            .accessibilityIdentifier("route-details-history")
        }
    }

    /// From its usual timetable, which today's may differ from
    private var text: String? {
        if history.onlyCancelled { return NativeStrings.string("history.onlyCancelled") }
        guard let usual = history.usualDelay, let due = history.arrivalTime else { return nil }
        if usual == 0, ClockFormat.time(train.arrivalTime, use12Hour: false) == due {
            return NativeStrings.string("history.usuallyOnTime")
        }
        let time =
            ClockFormat.delayedClockTime(due, delayMinutes: usual, use12Hour: uses12HourClock)
            ?? ClockFormat.clockTime(due, use12Hour: uses12HourClock)
        return time.map { NativeStrings.string("history.usually", $0) }
    }

    private func label(_ text: String) -> some View {
        HStack(spacing: Spacing[2]) {
            Text(text)
                .font(theme.labelFont(size: 14))
                .foregroundStyle(theme.colors.text)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward")
                .systemFont(size: 12, weight: .semibold)
                .foregroundStyle(theme.colors.label)
                .padding(.trailing, TimelineGrid.inset)
        }
        .maxFontScale(1.2)
    }
}

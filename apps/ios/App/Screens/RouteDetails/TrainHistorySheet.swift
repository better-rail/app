import BetterRailKit
import BetterRailUI
import SwiftUI

/// Whether a train arrives on time: one sentence, and a mark for each of its last days. The Android app's is
/// `ui/history/TrainHistorySheet.kt`.
struct TrainHistorySheet: View {
    let departure: Date
    let days: [HistoryDay]

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.uses12HourClock) private var uses12HourClock
    @ScaledMetric(relativeTo: .title) private var headlineSize: CGFloat = 25

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(NativeStrings.string("history.train", ClockFormat.time(departure, use12Hour: uses12HourClock)))
                .historyFont(size: 12, weight: .medium, wide: true)
                .foregroundStyle(theme.colors.label)
            headline
                .padding(.top, Spacing[1])
                .padding(.bottom, Spacing[5])
            HistoryChart(days: days)
            HistoryLegend(outcomes: [.onTime, .late, .cancelled].filter { outcome in days.contains { $0.outcome == outcome } })
                .padding(.top, 18)
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Spacing[5])
        .padding(.top, Spacing[6])
        .padding(.bottom, Spacing[4])
        .accessibilityIdentifier("train-history-sheet")
    }

    /// What the chart draws, in a sentence. On one line where it fits, slightly smaller if need be; otherwise it breaks
    /// where its string has a line break, so that a count stays with what it counts.
    private var headline: some View {
        let counted = days.filter { $0.outcome != .unknown }
        let onTime = counted.count { $0.outcome == .onTime }
        let all = NativeStrings.string("history.all", counted.count)
        let (key, count, color): (String, String, DynamicColor) =
            if onTime == counted.count {
                ("history.headline", all, HistoryColors.onTime)
            } else if counted.allSatisfy({ $0.outcome == .cancelled }) {
                ("history.headlineCancelled", all, theme.colors.text)
            } else if counted.allSatisfy({ $0.outcome == .late }) {
                ("history.headlineLate", all, HistoryColors.late)
            } else {
                ("history.headline", NativeStrings.string("history.count", onTime, counted.count), theme.colors.text)
            }
        let broken = NativeStrings.string(key, count)
        let line = broken.replacingOccurrences(of: "\n", with: " ")
        return ViewThatFits(in: .horizontal) {
            sentence(line, count: count, color: color)
            sentence(line, count: count, color: color, scale: 0.92)
            if broken != line {
                sentence(broken, count: count, color: color)
                sentence(broken, count: count, color: color, scale: 0.92)
            }
            sentence(line, count: count, color: color)
        }
        .foregroundStyle(theme.colors.text)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
    }

    /// `Font.history`; Heebo in Hebrew, or the accent theme's own font
    private func sentence(_ text: String, count: String, color: DynamicColor, scale: CGFloat = 1) -> some View {
        let ownFont = theme.hasFont(.heading) || language == .hebrew
        func font(_ weight: Font.Weight) -> Font {
            ownFont
                ? theme.headingFont(size: 28 * scale, weight: weight)
                : .history(size: headlineSize * scale, weight: weight, wide: true, language: language)
        }
        var sentence = AttributedString(text)
        if let range = sentence.range(of: count) {
            sentence[range].font = font(.bold)
            sentence[range].foregroundColor = color.color
        }
        return Text(sentence).font(font(.semibold)).tracking(ownFont ? 0 : language == .arabic ? 0 : -0.6)
    }
}

private extension Font {
    /// SF, wide where it stands out. SF's Hebrew and Arabic letters have no wide cut to go with wide digits, so Hebrew
    /// is in the app's Heebo throughout, and Arabic, which Heebo lacks, in SF Rounded.
    static func history(size: CGFloat, weight: Font.Weight, wide: Bool, language: AppLanguage) -> Font {
        language == .arabic
            ? .system(size: size, weight: weight, design: .rounded)
            : .system(size: size, weight: weight).width(wide ? .expanded : .standard)
    }
}

private extension View {
    /// `Font.history` at a size that follows Dynamic Type; Heebo in Hebrew, or the accent theme's own label font
    func historyFont(size: CGFloat, weight: Font.Weight = .regular, wide: Bool = false) -> some View {
        modifier(HistoryFont(size: size, weight: weight, wide: wide))
    }
}

private struct HistoryFont: ViewModifier {
    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @ScaledMetric private var scale: CGFloat
    let size: CGFloat
    let weight: Font.Weight
    let wide: Bool

    init(size: CGFloat, weight: Font.Weight, wide: Bool) {
        _scale = ScaledMetric(wrappedValue: 1, relativeTo: .closest(to: size))
        self.size = size
        self.weight = weight
        self.wide = wide
    }

    func body(content: Content) -> some View {
        // Heebo and SF Rounded look smaller than wide SF
        let size = wide && language.isRightToLeft ? size + 2 : size
        content.font(
            theme.hasFont(.label) || language == .hebrew
                ? theme.labelFont(size: size, weight: weight)
                : .history(size: size * scale, weight: weight, wide: wide, language: language))
    }
}

/// Mint for on time, amber for late
private enum HistoryColors {
    static let onTime = DynamicColor(light: .argb(0xFF1F_A67D), dark: .argb(0xFF5F_D6B0))
    static let late = DynamicColor(light: .argb(0xFFE0_8600), dark: .argb(0xFFFF_B340))
}

/// A tick for a day on time; only a late one rises, by its minutes. The newest day is on the right in every language.
private struct HistoryChart: View {
    let days: [HistoryDay]

    @Environment(\.appTheme) private var theme

    private static let mark: CGFloat = 24
    /// The tallest bar
    private static let room: CGFloat = 108
    /// With nobody later than this the bars stay low
    private static let leastScale = 15

    var body: some View {
        let scale = max(Self.leastScale, days.compactMap(\.delayMinutes).max() ?? 0)
        VStack(spacing: Spacing[2]) {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.element.date) { index, day in
                    if index > 0 { Spacer(minLength: 0) }
                    VStack(spacing: Spacing[1]) {
                        if day.outcome == .late, let delay = day.delayMinutes {
                            Text(verbatim: String(delay))
                                .historyFont(size: 13, weight: .bold, wide: true)
                                .foregroundStyle(HistoryColors.late)
                                .fixedSize()
                            Capsule()
                                .fill(HistoryColors.late)
                                .frame(height: Self.mark + (Self.room - Self.mark) * CGFloat(delay) / CGFloat(scale))
                        } else {
                            HistoryMark(outcome: day.outcome, size: Self.mark)
                        }
                    }
                    .frame(width: Self.mark)
                }
            }
            HStack {
                Text(days.first.map { Self.dayAndMonth($0.date) } ?? "")
                Spacer()
                Text(days.last.map(newest) ?? "")
            }
            .historyFont(size: 13)
            .foregroundStyle(theme.colors.label)
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func newest(_ day: HistoryDay) -> String {
        guard let date = IsraelTime.day(fromAPI: day.date) else { return "" }
        if IsraelTime.calendar.isDateInToday(date) { return NativeStrings.string("history.today") }
        if IsraelTime.calendar.isDateInYesterday(date) { return NativeStrings.string("history.yesterday") }
        return Self.dayAndMonth(day.date)
    }

    private var spoken: String {
        days.compactMap { day in
            let date = Self.dayAndMonth(day.date)
            return switch day.outcome {
            case .onTime: "\(date), \(NativeStrings.string("history.onTimeDay"))"
            case .late: NativeStrings.string("history.lateBy", date, day.delayMinutes ?? 0)
            case .cancelled: "\(date), \(NativeStrings.string("history.cancelled"))"
            case .unknown: nil
            }
        }
        .joined(separator: ". ")
    }

    /// "2026-12-09" → "9.12"
    private static func dayAndMonth(_ date: String) -> String {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? "\(parts[2]).\(parts[1])" : date
    }
}

/// A day that has no height
private struct HistoryMark: View {
    let outcome: HistoryDay.Outcome
    let size: CGFloat

    @Environment(\.appTheme) private var theme

    var body: some View {
        Group {
            switch outcome {
            case .onTime:
                // The tick is cut out of the circle, whatever the sheet's material
                Image(systemName: "checkmark.circle.fill").resizable().foregroundStyle(HistoryColors.onTime)
            case .late:
                Circle().fill(HistoryColors.late)
            case .cancelled:
                Image(systemName: "xmark.circle").resizable().foregroundStyle(theme.colors.label)
            case .unknown:
                Circle().fill(theme.colors.dim.color.opacity(0.5)).frame(width: 6, height: 6)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Only what the chart has; a dot for a day nothing is known of says so by itself
private struct HistoryLegend: View {
    let outcomes: [HistoryDay.Outcome]

    @Environment(\.appTheme) private var theme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { items(outcomes) }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 16) { items(outcomes.prefix(2)) }
                items(outcomes.dropFirst(2))
            }
            VStack(alignment: .leading, spacing: 6) { items(outcomes) }
        }
        .historyFont(size: 13)
        .foregroundStyle(theme.colors.label)
    }

    private func items(_ outcomes: some RandomAccessCollection<HistoryDay.Outcome>) -> some View {
        ForEach(Array(outcomes), id: \.self) { outcome in
            HStack(spacing: 6) {
                HistoryMark(outcome: outcome, size: 13)
                Text(label(outcome)).fixedSize()
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func label(_ outcome: HistoryDay.Outcome) -> String {
        switch outcome {
        case .onTime: NativeStrings.string("history.legendOnTime", TrainHistory.lateMinutes - 1)
        case .late: NativeStrings.string("history.legendLate")
        case .cancelled, .unknown: NativeStrings.string("history.cancelled")
        }
    }
}

#if DEBUG
#Preview("Train history") {
    let train = RouteFixtures.route(9, 15).trains[0]
    TrainHistorySheet(departure: train.departureTime, days: TrainHistory.simulated(TrainHistoryKey(train)).days)
        .appLanguage(.hebrew)
}
#endif

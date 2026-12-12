import BetterRailKit
import BetterRailUI
import SwiftUI

/// `voucher-hero.tsx`: the trip, styled like the home screen widget: a dimmed station photo with the times over it.
struct VoucherHero: View {
    var trainNumber: Int?
    let departureTime: Date
    /// Left out for a ride that repeats, whose arrival changes with the day's train
    var arrivalTime: Date?
    let fromStationId: Int
    let toStationId: Int
    /// nil fits the card to its content (RN's "auto")
    var height: CGFloat? = 190
    var cornerRadius: CGFloat = 22
    /// "Departure" above the time; off where the time speaks for itself, like the Auto Start sheet
    var departureLabel = true

    @Environment(\.appLanguage) private var language
    @Environment(\.uses12HourClock) private var uses12HourClock
    @Environment(\.layoutDirection) private var layoutDirection

    // The widget's muted gray for arrival, readable over the dimmed photo
    private static let muted = Color(red: 0xA1 / 255, green: 0xA1 / 255, blue: 0xA6 / 255)

    // Heebo's descent and natural line height as fractions of the font size (862 and 3008 of 2048 units)
    private static let heeboDescent: CGFloat = 862 / 2048
    private static func heeboLine(_ size: CGFloat) -> CGFloat { size * 3008 / 2048 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            stations
            if height != nil { Spacer(minLength: 0) }
            times.padding(.top, departureLabel ? 0 : Spacing[3])
        }
        .padding(Spacing[4])
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: height)
        .background {
            ZStack {
                Palette.black.color
                StationPhoto(stationId: fromStationId, showsPlaceholder: false).blur(radius: 1.5, opaque: true)
                // The widget's treatment: the photo stays a texture, the text stays readable
                Color.black.opacity(0.74)
            }
        }
        .clipShape(shape)
        .shadow(color: .black.opacity(0.18), radius: 7, y: 4)
        .accessibilityElement(children: .combine)
    }

    private var stations: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Stations.app.name(fromStationId, language))
                .font(.heebo(18, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .heroTextShadow()
            HStack(spacing: 6) {
                // The symbol points left, forward in right-to-left layouts
                Image(systemName: "arrow.left")
                    .resizable()
                    .scaledToFit()
                    .fontWeight(.bold)
                    .frame(width: 9, height: 9)
                    .foregroundStyle(.black)
                    .scaleEffect(x: layoutDirection == .rightToLeft ? 1 : -1)
                    .frame(width: 15, height: 15)
                    .background(.white, in: .circle)
                    .accessibilityHidden(true)
                Text(Stations.app.name(toStationId, language))
                    .font(.heebo(15, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .heroTextShadow()
            }
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
    }

    private var times: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .lastTextBaseline, spacing: Spacing[4]) {
                VStack(alignment: .leading, spacing: 3) {
                    if departureLabel {
                        timeLabel(Localized.string("routes.departure"), color: Palette.pinky.color)
                    }
                    Text(ClockFormat.time(departureTime, use12Hour: uses12HourClock))
                        .font(.heebo(40, weight: .heavy))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .heroTextShadow()
                        // RN's 48pt line trims Heebo's taller one from the top, and its negative margin the descent
                        .padding(.top, 48 - Self.heeboLine(40))
                        .padding(.bottom, -(40 - 26) * Self.heeboDescent)
                }
                if let arrivalTime {
                    VStack(alignment: .leading, spacing: 4) {
                        timeLabel(Localized.string("routes.arrival"), color: Self.muted)
                        Text(ClockFormat.time(arrivalTime, use12Hour: uses12HourClock))
                            .font(.heebo(26, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(Self.muted)
                            .padding(.top, 34 - Self.heeboLine(26))
                    }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.large)
            if let trainNumber {
                Text(Localized.string("voucher.trainOnDate", trainNumber, Self.date(departureTime, language)))
                    .font(.heebo(13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
                    .dynamicTypeSize(...Typography.maxDynamicTypeSize)
            }
        }
    }

    private func timeLabel(_ text: String, color: Color) -> some View {
        Text(text.uppercased(with: language.locale))
            .font(.heebo(12, weight: .semibold))
            .tracking(0.4)
            .foregroundStyle(color)
    }

    /// "EEEE, d.M" on Israel's calendar: "Sunday, 15.11"
    private static func date(_ date: Date, _ language: AppLanguage) -> String {
        let formatter = DateFormatter()
        formatter.calendar = IsraelTime.calendar
        formatter.timeZone = IsraelTime.timeZone
        formatter.locale = Locale(identifier: language.rawValue)
        formatter.dateFormat = "EEEE, d.M"
        return formatter.string(from: date)
    }
}

extension View {
    fileprivate func heroTextShadow() -> some View {
        shadow(color: .black.opacity(0.6), radius: 4, y: 1)
    }
}

#if DEBUG
#Preview("Voucher hero") {
    let departure = IsraelTime.calendar.date(bySettingHour: 8, minute: 12, second: 0, of: .now) ?? .now
    VStack(spacing: Spacing[4]) {
        VoucherHero(
            trainNumber: 517, departureTime: departure, arrivalTime: departure.addingTimeInterval(38 * 60),
            fromStationId: 3700, toStationId: 680)
        VoucherHero(departureTime: departure, fromStationId: 680, toStationId: 3700, height: nil, departureLabel: false)
    }
    .padding()
    .appLanguage(.hebrew)
}
#endif

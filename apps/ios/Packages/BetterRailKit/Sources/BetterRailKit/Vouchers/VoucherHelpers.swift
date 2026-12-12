import Foundation

/// Jerusalem entry vouchers on routes (`voucher-helpers.ts`).
public enum VoucherHelpers {
    /// Jerusalem – Yitzhak Navon, the only station that requires an entry voucher
    public static let voucherStationId = 680

    /// The string key for "Voucher to Jerusalem" or "from Jerusalem", by where the voucher's leg departs.
    public static func titleKey(fromStationId: Int?) -> String {
        fromStationId == voucherStationId ? "voucher.titleFrom" : "voucher.titleTo"
    }

    /// The leg of a route that boards or alights at Yitzhak Navon.
    public static func voucherTrain(of route: RouteItem) -> Train? {
        route.trains.first { $0.originStationId == voucherStationId || $0.destinationStationId == voucherStationId }
    }

    /// The voucher the rider holds for the route's Yitzhak Navon leg, if any.
    public static func routeVoucher(_ vouchers: [Voucher], route: RouteItem) -> Voucher? {
        voucherTrain(of: route).flatMap { vouchers.vouchers(for: trip(of: $0)).first }
    }

    /// The trip a voucher for this train leg is ordered for.
    public static func trip(of train: Train) -> VoucherTrip {
        VoucherTrip(
            trainNumber: train.trainNumber, departureDate: voucherDate(departure: train.departureTime),
            fromStationId: train.originStationId, toStationId: train.destinationStationId
        )
    }

    /// The date Israel Rail keys a train's vouchers by (yyyy-MM-dd, Israel time).
    public static func voucherDate(departure: Date) -> String {
        IsraelTimeKeys.dayString(departure)
    }

    /// The planner chip's departure (`formatVoucherDeparture`): the time for today's train, with the weekday for a later one
    public static func chipDeparture(_ departure: Date, now: Date, language: AppLanguage, use12Hour: Bool) -> String {
        let time = ClockFormat.time(departure, use12Hour: use12Hour)
        let calendar = IsraelTime.calendar
        if calendar.isDate(departure, inSameDayAs: now) { return time }
        return "\(RelativeDateFormat.shortWeekday(departure, language: language, calendar: calendar)) \(time)"
    }

    /// Mirrors rail.co.il: bookable from `bookingWindowHours` before departure until `lateBookingMinutes` after arrival.
    public static func isBookable(departure: Date, arrival: Date, config: VoucherConfig, now: Date) -> Bool {
        let opensAt = departure.addingTimeInterval(-config.bookingWindowHours * 3600)
        let closesAt = arrival.addingTimeInterval(config.lateBookingMinutes * 60)
        return now >= opensAt && now <= closesAt
    }

    /// Normalizes an Israeli mobile number to the 05XXXXXXXX form Israel Rail expects, or nil if it isn't one.
    public static func normalizeIsraeliMobile(_ input: String) -> String? {
        var digits = String(input.unicodeScalars.filter { ("0"..."9").contains($0) }.map(Character.init))
        if digits.hasPrefix("972") { digits = "0" + digits.dropFirst(3) }
        return digits.wholeMatch(of: /05[0-9]{8}/) != nil ? digits : nil
    }

    /// The code in Israel Rail's SMS: exactly `length` digits, not part of a longer number. Nil when there's none.
    public static func extractCode(from message: String, length: Int) -> String? {
        let scalars = Array(message.unicodeScalars)
        let isDigit = { (index: Int) in index >= 0 && index < scalars.count && ("0"..."9").contains(scalars[index]) }
        var start = 0
        while start + length <= scalars.count {
            // A run of exactly `length` digits, not preceded or followed by another digit
            if !isDigit(start - 1), (start..<start + length).allSatisfy(isDigit), !isDigit(start + length) {
                return String(String.UnicodeScalarView(scalars[start..<start + length]))
            }
            start += 1
        }
        return nil
    }
}

/// Israel-time keys the API and the stores use (RN's `formatDateForAPI` on its Israel wall-clock times).
enum IsraelTimeKeys {
    /// yyyy-MM-dd
    static func dayString(_ date: Date) -> String {
        let c = IsraelTime.calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// HH:mm
    static func timeString(_ date: Date) -> String {
        let c = IsraelTime.calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// yyyy-MM-dd'T'HH:mm, which sorts as the time does
    static func minuteKey(_ date: Date) -> String {
        "\(dayString(date))T\(timeString(date))"
    }
}

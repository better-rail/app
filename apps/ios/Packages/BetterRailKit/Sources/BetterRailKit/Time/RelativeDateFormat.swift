import Foundation

/// date-fns 2.30 `formatRelative(date, now)` in the app's locales (`useFormattedDate` in `i18n/formatted-date.ts`,
/// Android `DateFormatting.relative`): "today at 5:30 PM", "היום בשעה 17:30", a weekday within the week, else a date.
/// Uses the device's calendar and time zone, as RN's JavaScript dates do, except the planner's label (Israel time).
public enum RelativeDateFormat {
    /// The planner's date field: nil within two minutes of `now` (shown as "Now"), else the relative date. In Israel
    /// time on any device, as the planned time is an Israel wall-clock time (like Android).
    public static func plannerLabel(
        _ date: Date, now: Date, language: AppLanguage, calendar: Calendar = IsraelTime.calendar
    ) -> String? {
        // differenceInMinutes truncates, so anything under two minutes ahead (or in the past) is "now"
        guard date.timeIntervalSince(now) >= 120 else { return nil }
        return relative(date, now: now, language: language, calendar: calendar)
    }

    public static func relative(_ date: Date, now: Date, language: AppLanguage, calendar: Calendar = .current) -> String {
        let days =
            calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date))
            .day ?? 0
        let token: Token =
            switch days {
            case ..<(-6): .other
            case ..<(-1): .lastWeek
            case ..<0: .yesterday
            case ..<1: .today
            case ..<2: .tomorrow
            case ..<7: .nextWeek
            default: .other
            }
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: date)
        let p = time(hour: parts.hour ?? 0, minute: parts.minute ?? 0, language: language)
        let weekdayIndex = (parts.weekday ?? 1) - 1
        let weekday = weekdays[language]?[weekdayIndex] ?? ""
        let (year, month, day) = (parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        let shortDate =
            switch language {
            case .hebrew: "\(day).\(month).\(year)"
            case .russian: String(format: "%02d.%02d.%d", day, month, year)
            case .english, .arabic: String(format: "%02d/%02d/%04d", month, day, year)
            }

        switch language {
        case .english:
            return switch token {
            case .lastWeek: "last \(weekday) at \(p)"
            case .yesterday: "yesterday at \(p)"
            case .today: "today at \(p)"
            case .tomorrow: "tomorrow at \(p)"
            case .nextWeek: "\(weekday) at \(p)"
            case .other: shortDate
            }
        case .hebrew:
            return switch token {
            case .lastWeek: "\(weekday) שעבר בשעה \(p)"
            case .yesterday: "אתמול בשעה \(p)"
            case .today: "היום בשעה \(p)"
            case .tomorrow: "מחר בשעה \(p)"
            case .nextWeek: "\(weekday) בשעה \(p)"
            case .other: shortDate
            }
        case .arabic:
            return switch token {
            case .lastWeek: "أخر \(weekday) عند \(p)"
            case .yesterday: "أمس عند \(p)"
            case .today: "اليوم عند \(p)"
            case .tomorrow: "غداً عند \(p)"
            case .nextWeek: "\(weekday) عند \(p)"
            case .other: shortDate
            }
        case .russian:
            switch token {
            case .lastWeek, .nextWeek:
                return russianWeekday(date, now: now, token: token) + " в \(p)"
            case .yesterday: return "вчера в \(p)"
            case .today: return "сегодня в \(p)"
            case .tomorrow: return "завтра в \(p)"
            case .other: return shortDate
            }
        }
    }

    /// date-fns' abbreviated weekday (`EEE`): "Sun", "יום א׳"
    public static func shortWeekday(_ date: Date, language: AppLanguage, calendar: Calendar = .current) -> String {
        shortWeekdays[language]?[calendar.component(.weekday, from: date) - 1] ?? ""
    }

    private enum Token { case lastWeek, yesterday, today, tomorrow, nextWeek, other }

    private static let shortWeekdays: [AppLanguage: [String]] = [
        .english: ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"],
        .hebrew: ["יום א׳", "יום ב׳", "יום ג׳", "יום ד׳", "יום ה׳", "יום ו׳", "שבת"],
        .arabic: ["أحد", "اثنـ", "ثلا", "أربـ", "خميـ", "جمعة", "سبت"],
        .russian: ["вск", "пнд", "втр", "срд", "чтв", "птн", "суб"],
    ]

    /// The locale's short time (`p`): "h:mm a" in English and Arabic, "H:mm" in Hebrew and Russian
    private static func time(hour: Int, minute: Int, language: AppLanguage) -> String {
        let mm = String(format: "%02d", minute)
        switch language {
        case .hebrew, .russian:
            return "\(hour):\(mm)"
        case .english, .arabic:
            let hour12 = hour % 12 == 0 ? 12 : hour % 12
            let period = language == .english ? (hour < 12 ? "AM" : "PM") : (hour < 12 ? "ص" : "م")
            return "\(hour12):\(mm) \(period)"
        }
    }

    /// date-fns' wide weekday names, Sunday first
    private static let weekdays: [AppLanguage: [String]] = [
        .english: ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"],
        .hebrew: ["יום ראשון", "יום שני", "יום שלישי", "יום רביעי", "יום חמישי", "יום שישי", "יום שבת"],
        .arabic: ["الأحد", "الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت"],
        .russian: ["воскресенье", "понедельник", "вторник", "среда", "четверг", "пятница", "суббота"],
    ]

    /// Russian names the day in the accusative, "в прошлый/следующий" outside the current week (Monday first). date-fns
    /// reads the weekday and the week in UTC.
    private static func russianWeekday(_ date: Date, now: Date, token: Token) -> String {
        let accusative = ["воскресенье", "понедельник", "вторник", "среду", "четверг", "пятницу", "субботу"]
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        utc.firstWeekday = 2
        let day = utc.component(.weekday, from: date) - 1
        let weekday = accusative[day]
        let sameWeek =
            utc.dateInterval(of: .weekOfYear, for: date)?.start == utc.dateInterval(of: .weekOfYear, for: now)?.start
        if sameWeek { return "\(day == 2 ? "во" : "в") \(weekday)" }
        let adjective =
            switch day {
            case 0: token == .lastWeek ? "прошлое" : "следующее"
            case 1, 2, 4: token == .lastWeek ? "прошлый" : "следующий"
            default: token == .lastWeek ? "прошлую" : "следующую"
            }
        return "в \(adjective) \(weekday)"
    }
}

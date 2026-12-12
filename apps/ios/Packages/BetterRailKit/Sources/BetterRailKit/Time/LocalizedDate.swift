import Foundation

/// The date-fns formats the route list shows dates in, with the locales RN loads (`enUS`, `he`, `arSA`, `ru`). Their
/// words and abbreviations differ from ICU's, so they are spelled out here. Dates are read on Israel's calendar.
public enum LocalizedDate {
    /// `localizedDate` (`formatted-date.ts`, "E, PP"): "Sat, Dec 12, 2026", "שבת, 12 בדצמ׳ 2026"
    public static func dayHeader(_ date: Date, language: AppLanguage) -> String {
        let parts = IsraelTime.calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        let (day, month, year) = (parts.day ?? 1, (parts.month ?? 1) - 1, parts.year ?? 0)
        let weekday = (parts.weekday ?? 1) - 1
        let table = Table.of(language)
        let medium: String =
            switch language {
            case .english, .arabic: "\(table.shortMonths[month]) \(day), \(year)"
            case .hebrew: "\(day) ב\(table.shortMonths[month]) \(year)"
            case .russian: "\(day) \(table.shortMonths[month]) \(year) г."
            }
        return "\(table.shortWeekdays[weekday]), \(medium)"
    }

    /// "eeee, dd/MM/yyyy", the route list warning's dates: "Saturday, 12/12/2026"
    public static func weekdayDate(_ date: Date, language: AppLanguage) -> String {
        let parts = IsraelTime.calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        let weekday = Table.of(language).weekdays[(parts.weekday ?? 1) - 1]
        return String(format: "%@, %02d/%02d/%04d", weekday, parts.day ?? 1, parts.month ?? 1, parts.year ?? 0)
    }

    private struct Table {
        var shortWeekdays: [String]
        var weekdays: [String]
        var shortMonths: [String]

        static func of(_ language: AppLanguage) -> Table {
            switch language {
            case .english: english
            case .hebrew: hebrew
            case .arabic: arabic
            case .russian: russian
            }
        }

        static let english = Table(
            shortWeekdays: ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"],
            weekdays: ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"],
            shortMonths: ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"])
        static let hebrew = Table(
            shortWeekdays: ["יום א׳", "יום ב׳", "יום ג׳", "יום ד׳", "יום ה׳", "יום ו׳", "שבת"],
            weekdays: ["יום ראשון", "יום שני", "יום שלישי", "יום רביעי", "יום חמישי", "יום שישי", "יום שבת"],
            shortMonths: ["ינו׳", "פבר׳", "מרץ", "אפר׳", "מאי", "יוני", "יולי", "אוג׳", "ספט׳", "אוק׳", "נוב׳", "דצמ׳"])
        static let arabic = Table(
            shortWeekdays: ["أحد", "اثنـ", "ثلا", "أربـ", "خميـ", "جمعة", "سبت"],
            weekdays: ["الأحد", "الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت"],
            shortMonths: ["ينا", "فبر", "مارس", "أبريل", "مايو", "يونـ", "يولـ", "أغسـ", "سبتـ", "أكتـ", "نوفـ", "ديسـ"])
        static let russian = Table(
            shortWeekdays: ["вск", "пнд", "втр", "срд", "чтв", "птн", "суб"],
            weekdays: ["воскресенье", "понедельник", "вторник", "среда", "четверг", "пятница", "суббота"],
            shortMonths: [
                "янв.", "фев.", "мар.", "апр.", "мая", "июн.", "июл.", "авг.", "сент.", "окт.", "нояб.", "дек.",
            ])
    }
}

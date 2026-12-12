import Foundation

/// date-fns `formatDuration` in the app's languages (`formatRouteDuration` in `date-helpers.ts`; Android's
/// `DateFormatting.duration`).
public enum DurationFormat {
    /// A route's duration: "1 hour 5 minutes", "שעה ו- 5 דקות", joined with the language's delimiter
    public static func route(_ interval: TimeInterval, language: AppLanguage) -> String {
        // intervalToDuration drops the seconds
        let total = max(Int(interval / 60), 0)
        let parts = [(total / 1440, Unit.day), (total % 1440 / 60, .hour), (total % 60, .minute)]
            .filter { $0.0 > 0 }
            .map { unit($0.0, $0.1, language) }
        let delimiter =
            switch language {
            case .hebrew: " ו- "
            case .arabic: " و- "
            case .english, .russian: " "
            }
        return parts.joined(separator: delimiter)
    }

    private enum Unit { case day, hour, minute }

    private static func unit(_ count: Int, _ unit: Unit, _ language: AppLanguage) -> String {
        switch language {
        case .english:
            let word = switch unit {
            case .day: "day"
            case .hour: "hour"
            case .minute: "minute"
            }
            return count == 1 ? "1 \(word)" : "\(count) \(word)s"
        case .hebrew:
            let forms = switch unit {
            case .day: ("יום", "יומיים", "ימים")
            case .hour: ("שעה", "שעתיים", "שעות")
            case .minute: ("דקה", "שתי דקות", "דקות")
            }
            return count == 1 ? forms.0 : count == 2 ? forms.1 : "\(count) \(forms.2)"
        case .arabic:
            let forms = switch unit {
            case .day: ("يوم واحد", "يومين", "أيام", "يوم")
            case .hour: ("ساعة واحدة", "ساعتين", "ساعات", "ساعة")
            case .minute: ("دقيقة واحدة", "دقيقتين", "دقائق", "دقيقة")
            }
            // Western digits, as the times beside them
            return switch count {
            case 1: forms.0
            case 2: forms.1
            case 3...10: "\(count) \(forms.2)"
            default: "\(count) \(forms.3)"
            }
        case .russian:
            let forms = switch unit {
            case .day: ("день", "дня", "дней")
            case .hour: ("час", "часа", "часов")
            case .minute: ("минута", "минуты", "минут")
            }
            let (rem10, rem100) = (count % 10, count % 100)
            let form =
                rem10 == 1 && rem100 != 11 ? forms.0 : (2...4).contains(rem10) && !(10...20).contains(rem100) ? forms.1 : forms.2
            return "\(count) \(form)"
        }
    }
}

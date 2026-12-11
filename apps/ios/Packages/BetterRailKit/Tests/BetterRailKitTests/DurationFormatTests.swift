import Testing

@testable import BetterRailKit

/// date-fns `formatDuration` with the app's locales and delimiters (Android's `DateFormattingTest`)
struct DurationFormatTests {
    @Test func formatsRouteDurationsPerLanguage() {
        let minutes = { (count: Double) in count * 60 }
        #expect(DurationFormat.route(minutes(20), language: .hebrew) == "20 דקות")
        #expect(DurationFormat.route(minutes(65), language: .hebrew) == "שעה ו- 5 דקות")
        #expect(DurationFormat.route(minutes(122), language: .hebrew) == "שעתיים ו- שתי דקות")
        #expect(DurationFormat.route(minutes(61), language: .english) == "1 hour 1 minute")
        #expect(DurationFormat.route(minutes(120), language: .english) == "2 hours")
        #expect(DurationFormat.route(minutes(21), language: .russian) == "21 минута")
        #expect(DurationFormat.route(minutes(72), language: .russian) == "1 час 12 минут")
        #expect(DurationFormat.route(minutes(63), language: .arabic) == "ساعة واحدة و- 3 دقائق")
        #expect(DurationFormat.route(minutes(38) + 59, language: .english) == "38 minutes")
    }
}

import BetterRailKit
import Foundation
import WidgetKit

struct TrainDetail: TimelineEntry {
    enum Status {
        case train
        /// No more trains today (or none at all)
        case noTrains
        /// The timetable couldn't be fetched
        case failed
        /// The configuration lost a station: the rider has to edit the widget
        case unconfigured
    }

    var date: Date
    var status: Status = .train
    let departureDate: Date
    let departureTime: String
    let arrivalTime: String
    let platform: Int
    let trainNumber: Int
    let origin: WidgetStation
    let destination: WidgetStation
    let label: String?
    var upcomingTrains: [UpcomingTrain]?
    /// The widget's width (`context.displaySize`), which tells the phone's screen size apart
    var displayWidth: CGFloat?

    var isTomorrow: Bool { IsraelTime.calendar.isDateInTomorrow(departureDate) }

    var errorMessage: String? {
        switch status {
        case .train: nil
        case .noTrains:
            Calendar(identifier: .hebrew).isDateInWeekend(date)
                ? String(localized: "No trains for today.") : String(localized: "No more trains for today.")
        case .failed: String(localized: "Something went wrong.")
        case .unconfigured: String(localized: "Edit the widget to choose your stations.")
        }
    }

    var isConfigured: Bool { status != .unconfigured }
}

struct UpcomingTrain: Identifiable {
    var id: Int { trainNumber }
    let departureTime: String
    let arrivalTime: String
    /// Kept separately since the display strings may be 12-hour
    let durationMinutes: Int
    let platform: Int
    let trainNumber: Int
}

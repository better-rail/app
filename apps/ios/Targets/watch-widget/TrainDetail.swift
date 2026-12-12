import BetterRailKit
import Foundation
import WidgetKit

struct TrainDetail: TimelineEntry {
  enum Status {
    case train
    /// No more trains today (legacy status code 300)
    case noTrains
    /// The request failed (legacy status code 404)
    case failed
  }

  var date: Date
  var status: Status = .train
  /// The first train's departure; nil for the snapshot and the empty entries
  let departureDate: Date?
  let departureTime: String
  let arrivalTime: String
  let platform: Int
  let trainNumber: Int
  let origin: Station
  let destination: Station
  let label: String?
  var upcomingTrains: [UpcomingTrain]?

  var isTomorrow: Bool {
    Calendar.current.isDateInTomorrow(departureDate ?? Date())
  }
}

struct UpcomingTrain: Identifiable {
  var id: Int { trainNumber }
  let departureTime: String
  let arrivalTime: String
  let platform: Int
  let trainNumber: Int
}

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
    /// The configuration has no station the catalog knows: the rider has to edit the complication
    case unconfigured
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

extension TrainDetail {
  static func unconfigured(date: Date = Date()) -> TrainDetail {
    let none = Station(id: "", hebrew: "", english: "", russian: "", arabic: "", lat: 0, lon: 0)
    return TrainDetail(
      date: date, status: .unconfigured, departureDate: nil, departureTime: "", arrivalTime: "", platform: 0,
      trainNumber: 0, origin: none, destination: none, label: nil, upcomingTrains: [])
  }
}

struct UpcomingTrain: Identifiable {
  var id: Int { trainNumber }
  let departureTime: String
  let arrivalTime: String
  let platform: Int
  let trainNumber: Int
}

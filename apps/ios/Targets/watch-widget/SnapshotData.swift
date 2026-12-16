import BetterRailKit
import Foundation

/// Sample times in the user's clock style, so the gallery matches the installed widget
private func snapshotTime(_ hour: Int, _ minute: Int) -> String {
  WatchLocale.time(Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date())
}

let upcomingTrainsSnapshot = [
  UpcomingTrain(departureTime: snapshotTime(10, 3), arrivalTime: snapshotTime(10, 29), platform: 3, trainNumber: 255),
  UpcomingTrain(departureTime: snapshotTime(10, 26), arrivalTime: snapshotTime(10, 52), platform: 2, trainNumber: 257),
  UpcomingTrain(departureTime: snapshotTime(11, 3), arrivalTime: snapshotTime(11, 29), platform: 3, trainNumber: 521),
  UpcomingTrain(departureTime: snapshotTime(11, 26), arrivalTime: snapshotTime(12, 3), platform: 2, trainNumber: 259),
  UpcomingTrain(departureTime: snapshotTime(12, 3), arrivalTime: snapshotTime(12, 29), platform: 3, trainNumber: 971),
]

/// Tel Aviv - HaShalom → Jerusalem - Yitzhak Navon unless given other stations
func createSnapshotEntry(origin: Station? = nil, destination: Station? = nil, label: String? = nil) -> TrainDetail {
  let stations = WatchLocale.stations
  let fallback = Station(id: "0", hebrew: "", english: "", russian: "", arabic: "", lat: 0, lon: 0)
  return TrainDetail(
    date: Date(),
    departureDate: nil,
    departureTime: snapshotTime(9, 43),
    arrivalTime: snapshotTime(10, 9),
    platform: 1,
    trainNumber: 261,
    origin: origin ?? stations["4600"] ?? fallback,
    destination: destination ?? stations["680"] ?? fallback,
    label: label,
    upcomingTrains: upcomingTrainsSnapshot
  )
}

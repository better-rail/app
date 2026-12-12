import BetterRailKit
import Foundation

/// A sample time today, in the rider's clock style, so the gallery matches the installed widget
private func snapshotTime(_ hour: Int, _ minute: Int) -> String {
    let date = IsraelTime.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now
    return WidgetEnvironment.time(date)
}

private func upcoming(_ departure: (Int, Int), _ arrival: (Int, Int), _ minutes: Int, _ platform: Int, _ train: Int)
    -> UpcomingTrain
{
    UpcomingTrain(
        departureTime: snapshotTime(departure.0, departure.1), arrivalTime: snapshotTime(arrival.0, arrival.1),
        durationMinutes: minutes, platform: platform, trainNumber: train)
}

var upcomingTrainsSnapshot: [UpcomingTrain] {
    [
        upcoming((10, 3), (10, 29), 26, 3, 255),
        upcoming((10, 26), (10, 52), 26, 2, 257),
        upcoming((11, 3), (11, 29), 26, 3, 521),
        upcoming((11, 26), (12, 3), 37, 2, 259),
        upcoming((12, 3), (12, 29), 26, 3, 971),
        upcoming((12, 26), (12, 52), 26, 2, 261),
        upcoming((13, 3), (13, 29), 26, 3, 523),
        upcoming((13, 26), (14, 3), 37, 2, 263),
        upcoming((14, 3), (14, 29), 26, 3, 973),
    ]
}

/// Tel Aviv HaShalom → Jerusalem Yitzhak Navon unless given other stations
func createSnapshotEntry(
    origin: WidgetStation = WidgetEnvironment.station("4600"),
    destination: WidgetStation = WidgetEnvironment.station("680"), label: String? = nil
) -> TrainDetail {
    TrainDetail(
        date: .now,
        departureDate: .now,
        departureTime: snapshotTime(9, 43),
        arrivalTime: snapshotTime(10, 9),
        platform: 1,
        trainNumber: 261,
        origin: origin,
        destination: destination,
        label: label,
        upcomingTrains: upcomingTrainsSnapshot
    )
}

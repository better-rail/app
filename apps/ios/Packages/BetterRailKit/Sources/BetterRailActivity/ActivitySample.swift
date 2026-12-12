import BetterRailKit
import Foundation

extension ActivityRoute {
    /// Hof HaCarmel → Tel Aviv Savidor (change) → Jerusalem Yitzhak Navon, leaving a few minutes after `now`: for
    /// previews and the app's debug activity, which never registers a ride with the server.
    public static func sample(now: Date = .now) -> ActivityRoute {
        func time(_ minutes: Int) -> String {
            let date = now.addingTimeInterval(TimeInterval(minutes * 60))
            let parts = IsraelTime.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            return String(
                format: "%04d-%02d-%02dT%02d:%02d:00", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
                parts.hour ?? 0, parts.minute ?? 0)
        }
        func clock(_ minutes: Int) -> String { String(time(minutes).dropFirst(11).prefix(5)) }

        return ActivityRoute(
            departureTime: time(3),
            arrivalTime: time(109),
            trains: [
                ActivityTrain(
                    trainNumber: 131, orignStation: 2300, destinationStation: 3700, arrivalTime: time(59),
                    departureTime: time(3),
                    stopStations: [
                        ActivityStopStation(stationId: 2800, platform: 1, arrivalTime: time(22), departureTime: time(23))
                    ],
                    routeStations: [ActivityRouteStation(stationId: 4600, arrivalTime: clock(65), platform: 1)],
                    originPlatform: 2, destPlatform: 3, trainPosition: ActivityTrainPosition(calcDiffMinutes: 2)
                ),
                ActivityTrain(
                    trainNumber: 7031, orignStation: 3700, destinationStation: 680, arrivalTime: time(109),
                    departureTime: time(70),
                    stopStations: [
                        ActivityStopStation(stationId: 8600, platform: 1, arrivalTime: time(82), departureTime: time(83))
                    ],
                    routeStations: [ActivityRouteStation(stationId: 680, arrivalTime: clock(109), platform: 1)],
                    originPlatform: 5, destPlatform: 1, trainPosition: ActivityTrainPosition(calcDiffMinutes: 2)
                ),
            ]
        )
    }
}

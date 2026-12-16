import BetterRailKit
import SwiftUI

struct TrainDetailsView: View {
  var trainRoute: RouteItem

  var body: some View {
    List {
      ForEach(trainRoute.trains.indices, id: \.self) { index in
        let train = trainRoute.trains[index]

        StationListItem(
          time: train.departureTime, delay: train.delay, stationName: train.originName,
          platform: train.originPlatform, trainNumber: train.trainNumber,
          stationId: String(train.originStationId))

        ForEach(train.stopStations, id: \.stationId) { stopStation in
          TrainStopListItem(stopStation: stopStation, delay: train.delay)
        }

        if trainRoute.isExchange && trainRoute.trains.count - 1 != index {
          TrainExchangeListItem(
            stationName: train.destinationName, time: train.arrivalTime, delay: train.delay,
            arrivalPlatform: train.destinationPlatform, departurePlatform: trainRoute.trains[index + 1].originPlatform)
        } else {
          StationListItem(
            time: train.arrivalTime, delay: train.delay, stationName: train.destinationName,
            platform: train.destinationPlatform, stationId: String(train.destinationStationId))
        }
      }
    }
  }
}

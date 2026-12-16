import BetterRailKit
import SwiftUI

struct TrainStopListItem: View {
  var stopStation: StopStation
  var delay: Int
  
  var body: some View {
    HStack(alignment: .center) {
      HStack {
        VStack(spacing: delay > 0 ? -2 : nil) {
          if delay > 0 {
            Text(WatchLocale.time(stopStation.departureTime))
              .strikethrough()
              .font(Font.custom("Heebo", size: 10).bold())
          }
          
          Text(WatchLocale.time(stopStation.departureTime, delay: delay))
        }
        Text("・")
        Text(WatchLocale.stationName(stopStation.stationId))
      }
      .font(Font.custom("Heebo", size: 14).bold())
      .foregroundColor(.secondary)
    }
    .padding(.leading, 4)
  }
}

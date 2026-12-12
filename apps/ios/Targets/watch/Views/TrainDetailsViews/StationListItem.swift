import SwiftUI

struct StationListItem: View {
  let time: Date
  let delay: Int
  let stationName: String
  let platform: Int
  let trainNumber: Int?
  let stationId: String

  init(time: Date, delay: Int, stationName: String, platform: Int, trainNumber: Int? = nil, stationId: String) {
    self.time = time
    self.delay = delay
    self.stationName = stationName
    self.platform = platform
    self.trainNumber = trainNumber
    self.stationId = stationId
  }

  var body: some View {
    VStack(alignment: .leading) {
      HStack {
        Text(WatchLocale.time(time, delay: delay))
          .font(Font.custom("Heebo", size: 16)).fontWeight(.bold)

        if delay > 0 {
          Text(WatchLocale.time(time))
            .strikethrough()
            .fontWeight(.bold)
            .foregroundColor(.gray)
            .font(Font.custom("Heebo", size: 12))

          Spacer()

          if trainNumber != nil {
            Text("+\(String(delay)) min")
              .font(Font.custom("Heebo", size: 13))
              .fontWeight(.bold)
              .padding(.horizontal, 6)
              .background(.red)
              .cornerRadius(16)
          }
        } else {
          Spacer()
        }
      }
      .frame(maxWidth: .infinity)
      Text(stationName)
        .font(Font.custom("Heebo", size: 18)).fontWeight(.medium)

      if let trainNumber {
        Text("train \(String(trainNumber)) platform \(String(platform))")
          .font(Font.custom("Heebo", size: 13))
      } else {
        Text("platform \(String(platform))")
          .font(Font.custom("Heebo", size: 13))
      }
    }
    .listRowBackground(StationImageBackground(stationId).cornerRadius(10))
  }
}

import BetterRailUI
import SwiftUI

struct StationImageBackground: View {
  let stationId: String
  let isFullScreen: Bool

  let deviceSize = WKInterfaceDevice.current().screenBounds

  init(_ stationId: String, isFullScreen: Bool = false) {
    self.stationId = stationId
    self.isFullScreen = isFullScreen
  }

  var body: some View {
    ZStack {
      // BetterRailUI's station photos
      if let stationImage = StationPhotos.image(for: stationId) {
        if isFullScreen {
          stationImage
            .resizable()
            .scaledToFill()
            .frame(width: deviceSize.width, height: deviceSize.height)
            .edgesIgnoringSafeArea(.all)
        } else {
          stationImage.resizable()
        }
        Rectangle().foregroundColor(Color(.sRGB, red: 0, green: 0, blue: 0, opacity: isFullScreen ? 0.65 : 0.45))
      } else {
        Rectangle().fill(Color("midnightBlue"))
      }
    }
  }
}

#Preview {
  StationImageBackground("4600")
  StationImageBackground("0")
}

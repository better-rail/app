import BetterRailKit
import SwiftUI

struct FavoriteRouteView: View {
  @StateObject var route: RouteViewModel
  var label: String?

  @StateObject var minuteTimer = MinuteTimer()

  let deviceWidth = WKInterfaceDevice.current().screenBounds.width
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var trainNumber: Int {
    route.nextTrain?.trains.first?.trainNumber ?? 0
  }

  var platform: Int {
    route.nextTrain?.trains.first?.originPlatform ?? 0
  }

  var delay: Int {
    route.nextTrain?.trains.first?.delay ?? 0
  }

  var departureDate: Date {
    guard let train = route.nextTrain?.trains.first else {
      return Date.now
    }

    return train.departureTime.addingTimeInterval(TimeInterval(train.delay) * 60)
  }

  var minutesLeft: Int {
    let timeInterval = departureDate.timeIntervalSinceNow
    let minutes = Int(ceil(timeInterval / 60))
    return minutes < 0 ? 0 : minutes
  }

  var fallbackText: String? {
    if minutesLeft <= 0 {
      return "Now"
    }

    if minutesLeft > 60 {
      return WatchLocale.time(departureDate)
    }

    return nil
  }

  var isTomorrowText: Bool {
    return minutesLeft > 60 && route.nextTrain?.isTomorrow ?? false
  }

  var body: some View {
    TabView {
      VStack(alignment: .leading) {
        routeName
          .padding(.top, -8)
        CriticalAlertsButton()

        Spacer()
        if !route.loading && route.nextTrain == nil {
          HStack {
            Spacer()
            if let errorMessage = route.errorMessage {
              InfoMessage(imageName: "wifi.exclamationmark", message: errorMessage) {
                route.shouldRefetchRoutes()
              }
            } else {
              InfoMessage(imageName: "tram", message: String(localized: "no-trains-found"))
            }
            Spacer()
          }
        } else {
          nextTrain
          HStack {
            Spacer()
            Text(platform != 0
                 ? String(localized: "platform \(String(platform)) train no. \(String(trainNumber))")
                 : String(localized: "train no. \(String(trainNumber))"))
              .bold()
              .skeletonable()
            Spacer()
          }
          .font(Font.custom("Heebo", size: deviceWidth < 170 ? 9 : 10))
          .padding(.bottom, 4)
        }
      }
      .padding(8)
      .edgesIgnoringSafeArea(.bottom)
      .background {
        ZStack {
          StationImageBackground(route.origin.id, isFullScreen: true)
          LinearGradient(colors: [.blue, .clear], startPoint: .bottom, endPoint: .top)
            .opacity(0.25)
        }
        .edgesIgnoringSafeArea(.all)
      }
      .contentShape(Rectangle())
      .setSkeleton(.constant(route.trains.isEmpty), animationType: .gradient(Color.gray.makeGradient().map { $0.opacity(0.2) }))
      .skeletonCornerRadius(6)

      NavigationStack {
        RoutesView(route: route)
          .navigationTitle(String(localized: "UPCOMING").capitalized)
          .background {
            LinearGradient(colors: [.blue, .clear], startPoint: .bottom, endPoint: .top)
              .opacity(0.15)
              .edgesIgnoringSafeArea(.all)
          }
      }
    }
    .onAppear {
      route.refreshNextTrainState()
    }
    .onReceive(minuteTimer.$currentTime) { _ in
      route.refreshNextTrainState()
    }
  }

  var routeName: some View {
    VStack(alignment: .leading) {
      if let label {
        Text(label)
          .font(.system(size: 24))
          .fontWeight(.medium)
      } else {
        Text(route.origin.name(in: WatchLocale.language))
          .font(.system(size: 16))
          .fontWeight(.medium)
          .padding(.bottom, -4)
        HStack(alignment: .lastTextBaseline, spacing: 2) {
          Image(systemName: "arrow.forward.circle.fill")
            .font(.system(size: 12))
          Text(route.destination.name(in: WatchLocale.language))
            .font(.system(size: 12))
        }
      }
    }
    .font(Font.custom("Heebo", size: 14))
  }

  var nextTrain: some View {
    VStack(alignment: .leading) {
      Text(isTomorrowText ? "TOMORROW" : "NEXT TRAIN")
        .font(Font.custom("Heebo", size: 11))
        .foregroundStyle(isTomorrowText ? Color("purply") : Color("pinky"))
        .padding(.bottom, -12)
      HStack(alignment: .firstTextBaseline) {
        if let fallbackText {
          Text(fallbackText)
        } else {
          let minutes = minutesLeft
          Text(String(minutes))
            .contentTransition(.numericText(countsDown: true))
            .animation(reduceMotion ? nil : .snappy, value: minutes)
          Text("min")
            .font(.system(size: 24, design: .rounded))
        }
      }
      .font(.system(size: 48, design: .rounded))
      .bold()
      .foregroundStyle(delay > 2 ? .red : .white)
      .skeletonable()
      .skeletonFrame(width: 100, height: 45)
      .padding(.top, -2)
    }
  }
}

#Preview {
  let stations = WatchLocale.stations.all
  FavoriteRouteView(route: RouteViewModel(origin: stations[0], destination: stations[2]), label: nil)
    .environment(\.criticalAlertsModel, CriticalAlertsViewModel())
}

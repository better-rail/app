import BetterRailKit
import SwiftUI

struct FavoriteRouteView: View {
  @State private var route: RouteViewModel
  var label: String?

  init(origin: Station, destination: Station, label: String?) {
    // Only the first instance is kept; the rest are never fetched
    _route = State(initialValue: RouteViewModel(origin: origin, destination: destination))
    self.label = label
  }

  var body: some View {
    TabView {
      // Re-rendered at the start of every minute, which also rolls over to the next train
      TimelineView(.everyMinute) { context in
        // The schedule's date is the minute's start; the clock is later on the first render
        NextTrainPage(route: route, label: label, now: max(context.date, .now))
      }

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
    .refreshesRoute(route)
  }
}

/// The next train's countdown at `now`.
private struct NextTrainPage: View {
  let route: RouteViewModel
  var label: String?
  let now: Date

  let deviceWidth = WKInterfaceDevice.current().screenBounds.width
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var upcoming: RouteItem? {
    route.nextTrain(at: now)
  }

  var trainNumber: Int {
    upcoming?.trains.first?.trainNumber ?? 0
  }

  var platform: Int {
    upcoming?.trains.first?.originPlatform ?? 0
  }

  var delay: Int {
    upcoming?.trains.first?.delay ?? 0
  }

  var departureDate: Date {
    guard let train = upcoming?.trains.first else {
      return now
    }

    return train.departureTime.addingTimeInterval(TimeInterval(train.delay) * 60)
  }

  var minutesLeft: Int {
    let timeInterval = departureDate.timeIntervalSince(now)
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
    return minutesLeft > 60 && upcoming?.isTomorrow ?? false
  }

  var body: some View {
    VStack(alignment: .leading) {
      routeName
        .padding(.top, -8)
      CriticalAlertsButton()

      Spacer()
      if !route.loading && upcoming == nil {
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
    .setSkeleton(.constant(upcoming == nil), animationType: .gradient(Color.gray.makeGradient().map { $0.opacity(0.2) }))
    .skeletonCornerRadius(6)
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
  FavoriteRouteView(origin: stations[0], destination: stations[2], label: nil)
    .environment(\.criticalAlertsModel, CriticalAlertsViewModel())
}

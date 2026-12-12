import BetterRailKit
import SwiftUI

func formatDaysDiff(day: Int) -> String {
  switch day {
  case 0:
    return String(localized: "UPCOMING").capitalized
  case 1:
    return String(localized: "TOMORROW").capitalized
  default:
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate("EEE, d/M")
    let departureDate = Calendar.current.date(byAdding: .day, value: day, to: .now.midnight) ?? .now
    return formatter.string(from: departureDate)
  }
}

struct RoutesView: View {
  @ObservedObject var route: RouteViewModel

  var grouppedTrains: [Int: [RouteItem]] {
    let futureTrains = route.trains.filter { train in
      guard let nextTrain = route.nextTrain else {
        return true
      }

      let currentTrainDepartureTime = train.departureTime.addingTimeInterval(TimeInterval(train.delay) * 60)
      let nextTrainDepartureTime = nextTrain.departureTime.addingTimeInterval(TimeInterval(nextTrain.delay) * 60)
      return currentTrainDepartureTime >= nextTrainDepartureTime
    }

    return Dictionary(grouping: futureTrains) { train in
      Calendar.current.dateComponents([.day], from: .now.midnight, to: train.departureTime).day ?? 0
    }
  }

  var body: some View {
    VStack {
      if route.loading, route.trains.isEmpty {
        ProgressView()
          .progressViewStyle(.circular)
      } else if let errorMessage = route.errorMessage {
        InfoMessage(imageName: "wifi.exclamationmark", message: errorMessage) {
          route.shouldRefetchRoutes()
        }
      } else if route.trains.isEmpty {
        InfoMessage(imageName: "tram", message: String(localized: "no-trains-found"))
      } else {
        let groups = grouppedTrains
        List {
          ForEach(groups.keys.sorted(), id: \.self) { key in
            Section {
              ForEach(groups[key] ?? []) { trainDetails in
                RouteListItem(trainDetails: trainDetails)
              }
            } header: {
              if key == 0 {
                EmptyView()
              } else {
                Text(formatDaysDiff(day: key))
              }
            }
          }
        }
        .listStyle(.carousel)
        .environment(\.defaultMinListRowHeight, 50)
      }
    }
  }
}

struct RouteListItem: View {
  var trainDetails: RouteItem

  let deviceWidth = WKInterfaceDevice.current().screenBounds.width

  var body: some View {
    NavigationLink(destination: TrainDetailsView(trainRoute: trainDetails)) {
      ZStack {
        if trainDetails.delay > 0 {
          Text("+\(String(trainDetails.delay)) min")
            .font(Font.custom("Heebo", size: deviceWidth * 0.07))
            .fontWeight(.bold)
            .padding(.horizontal, 6)
            .background(.red)
            .cornerRadius(16)
        } else {
          Image(systemName: "arrow.forward")
        }

        HStack {
          Text(WatchLocale.time(trainDetails.departureTime))
          Spacer()
          Text(WatchLocale.time(trainDetails.arrivalTime))
        }
      }
    }
    .frame(height: 50)
  }
}

struct InfoMessage: View {
  var imageName: String
  var message: String
  var onTryAgain: (() -> Void)?

  var body: some View {
    VStack(alignment: .center) {
      Spacer()
      Image(systemName: imageName).padding(.vertical, 2.0).font(.system(size: 24))
      Text(message).font(Font.custom("Heebo", size: 14)).multilineTextAlignment(.center)
      if let onTryAgain {
        Button(action: onTryAgain, label: {
          Text("try again")
        })
      }
      Spacer()
    }
  }
}

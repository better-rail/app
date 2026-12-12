import WidgetKit
import SwiftUI

struct AccessoryEntryView: View {
  var entry: TrainDetail
  @Environment(\.widgetFamily) var widgetFamily
  
  var errorMessage: String? {
    getNoTrainsMessage(status: entry.status, date: entry.date)
  }
  
  var body: some View {
    switch widgetFamily {
    case .accessoryInline:
      if let errorMessage {
        Text(errorMessage)
      } else {
        Text("\(String(localized: entry.isTomorrow ? "TOMORROW" : "NEXT TRAIN")) \(entry.departureTime)")
      }
    case .accessoryCircular:
      ZStack {
        AccessoryWidgetBackground()
        if entry.status == .failed {
          Image(systemName: "wifi.exclamationmark")
            .resizable()
            .scaledToFit()
            .padding(12)
        } else if !shouldShowUpcomingTrain(entry.isTomorrow, entry.departureDate) || entry.status == .noTrains || entry.status == .unconfigured {
          Image(systemName: "tram")
            .resizable()
            .scaledToFit()
            .padding(12)
        } else {
          Text(entry.departureTime)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 4)
        }
      }
      .widgetBackground(WidgetBackground().frame(height: 170))
    case .accessoryCorner:
      if errorMessage != nil {
        Image(systemName: entry.status == .failed ? "wifi.exclamationmark" : "tram")
          .resizable()
          .scaledToFit()
          .padding(4)
          .widgetLabel {
            Text("BETTER RAIL")
          }
          .widgetBackground(WidgetBackground().frame(height: 170))
      } else {
        Text(entry.departureTime)
          .widgetCurvesContent()
          .widgetLabel {
            Text(entry.isTomorrow ? "TOMORROW" : "NEXT TRAIN")
              .foregroundColor(entry.isTomorrow ? Color("purply") : Color("pinky"))
          }
          .widgetBackground(WidgetBackground().frame(height: 170))
      }

    case .accessoryRectangular:
        GeometryReader { geometry in
          VStack(alignment: .leading) {
            if let label = entry.label {
              Text(label)
                .font(.system(size: geometry.size.width * 0.09))
                .lineLimit(1)
                .fontWeight(.medium)
            } else if entry.status != .unconfigured {
              // Use an explicit HStack rather than a single interpolated Text so the
              // layout direction (not the bidi algorithm) controls ordering. A single
              // Text with an embedded SF Symbol gets reordered in RTL, which swapped
              // the origin and destination on the lock screen.
              HStack(spacing: 3) {
                Text(formatStationName(entry.origin.name(in: WatchLocale.language)))
                Image(systemName: "arrow.forward.circle.fill")
                  .accessibilityHidden(true)
                Text(formatStationName(entry.destination.name(in: WatchLocale.language)))
              }
              .accessibilityElement(children: .combine)
              .font(.system(size: geometry.size.width * 0.09))
              .lineLimit(1)
              .fontWeight(.medium)
            }
            Spacer()
            HStack(alignment: .lastTextBaseline, spacing: 3.5) {
              if let errorMessage {
                Spacer()
                Text(errorMessage)
                  .multilineTextAlignment(.center)
                  .font(.system(size: geometry.size.width * 0.08))
                Spacer()
              } else {
                VStack(alignment: .leading) {
                  Text(entry.isTomorrow ? "TOMORROW" : "NEXT TRAIN")
                    .font(.system(size: geometry.size.width * 0.06))
                    .foregroundColor(entry.isTomorrow ? Color("purply") : Color("pinky"))
                    .offset(y: 4)
                  Text(entry.departureTime)
                    .bold()
                    .font(.system(size: geometry.size.width * 0.145, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
                
                if let upcomingTrains = entry.upcomingTrains?.prefix(2), !upcomingTrains.isEmpty {
                  VStack(alignment: .leading) {
                    Text("UPCOMING")
                      .font(.system(size: geometry.size.width * 0.055))
                      .foregroundColor(.gray)
                      .offset(y: 2)
                    
                    HStack(spacing: 3.5) {
                      ForEach(Array(upcomingTrains.enumerated()), id: \.offset) { index, upcomingTrain in
                        Text(upcomingTrain.departureTime)
                          .bold()
                          .font(.system(size: geometry.size.width * 0.1, design: .rounded))
                          .foregroundColor(.gray)
                          .fixedSize()
                      }
                    }
                  }
                }
              }
            }
          }
        }
        .widgetBackground(WidgetBackground().frame(height: 170))
    default:
      Text(entry.departureTime)
        .widgetBackground(WidgetBackground().frame(height: 170))
    }
  }
}


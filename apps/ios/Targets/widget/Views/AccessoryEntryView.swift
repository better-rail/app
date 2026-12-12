import SwiftUI
import WidgetKit

struct AccessoryEntryView: View {
    var entry: TrainDetail
    @Environment(\.widgetFamily) var widgetFamily

    var body: some View {
        switch widgetFamily {
        case .accessoryInline:
            if let errorMessage = entry.errorMessage {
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
                } else if !shouldShowUpcomingTrain(entry.isTomorrow, entry.departureDate) || entry.status == .noTrains {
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
            .widgetBackground(WidgetBackground(stationId: entry.origin.id).frame(height: 170))
        case .accessoryRectangular:
            GeometryReader { geometry in
                VStack(alignment: .leading) {
                    if let label = entry.label {
                        Text(label)
                            .font(.system(size: geometry.size.width * 0.09))
                            .lineLimit(1)
                            .fontWeight(.medium)
                    } else if entry.isConfigured {
                        // An HStack rather than one interpolated Text, so the layout direction (not the bidi algorithm)
                        // orders the stations: RTL reordered a Text with an embedded SF Symbol.
                        HStack(spacing: 3) {
                            Text(formatStationName(entry.origin.name))
                            Image(systemName: "arrow.forward.circle.fill")
                                .accessibilityHidden(true)
                            Text(formatStationName(entry.destination.name))
                        }
                        .accessibilityElement(children: .combine)
                        .font(.system(size: geometry.size.width * 0.09))
                        .lineLimit(1)
                        .fontWeight(.medium)
                    }
                    Spacer()
                    HStack(alignment: .lastTextBaseline, spacing: 3.5) {
                        if let errorMessage = entry.errorMessage {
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
                                        ForEach(Array(upcomingTrains.enumerated()), id: \.offset) { _, upcomingTrain in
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
            .widgetBackground(WidgetBackground(stationId: entry.origin.id).frame(height: 170))
        default:
            Text(entry.departureTime)
                .widgetBackground(WidgetBackground(stationId: entry.origin.id).frame(height: 170))
        }
    }
}

#Preview(as: .accessoryRectangular) {
    BetterRailWidget()
} timeline: {
    createSnapshotEntry()
}

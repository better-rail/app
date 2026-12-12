import WidgetKit
import SwiftUI

struct WidgetEntryView: View {
  var entry: TrainDetail
  @Environment(\.widgetFamily) var widgetFamily
  
  var nextTrainFontSize: CGFloat {
    widgetFamily == .systemSmall ? 36 : 32
  }
  
  /// The medium / large widget's width: 329 pt on 375 pt screens, 338 on 390–393, 348 and up on wider ones
  private var widgetWidth: CGFloat { entry.displayWidth ?? 338 }

  /// A screen wider than 400 pt
  var isLargeScreen: Bool {
    widgetWidth > 340
  }

  /// A screen wider than 375 pt
  var isMediumScreen: Bool {
    widgetWidth > 330
  }

  var errorMessage: String? {
    entry.errorMessage
  }
  
  var body: some View {
    VStack {
      HStack {
        VStack(alignment: .leading) {
          if entry.isConfigured {
            WidgetRouteView(originName: entry.origin.name, destinationName: entry.destination.name)
          }
          
          Spacer()
          
          HStack(alignment: .top) {
            VStack(alignment: .leading) {
              if let errorMessage {
                Text(errorMessage)
                  .foregroundColor(Color("pinky")).font(.system(size: 11.5)).fontWeight(.medium).padding(.trailing, 8)

              } else {
                HStack(alignment: .lastTextBaseline) {
                  VStack(alignment: .leading) {
                    Text(entry.isTomorrow ? "TOMORROW" : "NEXT TRAIN")
                      .fontWeight(.medium)
                      .preferredFont(size: 11.5)
                      .foregroundColor(entry.isTomorrow ? Color("purply") : Color("pinky"))
                      .widgetAccentable()

                    Text(entry.departureTime)
                      .foregroundColor(.white)
                      .lineLimit(1)
                      .minimumScaleFactor(0.7)
                  }

                  if (widgetFamily == .systemMedium ||
                      widgetFamily == .systemLarge) {
                    VStack(alignment: .leading) {
                      Text("ARRIVAL")
                        .preferredFont(size: 11).fontWeight(.medium)
                      
                      Text(entry.arrivalTime).font(.system(size: 22, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                    }.foregroundColor(.gray)
                    .padding(.leading,
                      widgetFamily == .systemLarge && isMediumScreen
                       ? 8 : 2)
                    
                    if (widgetFamily == .systemLarge) {
                      if (entry.platform != 0) {
                        VStack(alignment: .leading) {
                          Text("PLATFORM")
                            .preferredFont(size: 11).fontWeight(.medium)
                          
                          Text(String(entry.platform)).font(.system(size: 22, weight: .bold))
                        }
                        .foregroundColor(.gray)
                        .padding(.leading, isMediumScreen ? CGFloat(8.0) : 4.0)
                      }

                      // Every iOS 26 iPhone is at least 375 pt wide (RN hid this below 360)
                      VStack(alignment: .leading) {
                        Text(isMediumScreen ? "TRAIN NO." : "TRAIN")
                          .preferredFont(size: 11).fontWeight(.medium)

                        Text(String(entry.trainNumber)).font(.system(size: 22, weight: .bold))
                      }
                      .foregroundColor(.gray)
                      .padding(.leading, 8)
                    }
                  }
                }
                  .font(.system(size: nextTrainFontSize, weight: .bold))
                  
                if (widgetFamily != .systemLarge) {
                  if (entry.platform != 0) {
                    Text("Platform \(String(entry.platform))・Train \(String(entry.trainNumber))")
                      .font(.system(size: 11.5)).fontWeight(.medium).foregroundColor(.white).opacity(0.8)
                  } else {
                    Text("train \(String(entry.trainNumber))")
                      .font(.system(size: 11.5)).fontWeight(.medium).foregroundColor(.white).opacity(0.8)
                  }
                }
                
              }
            }
              
            
          }
        }
        .padding(.bottom, widgetFamily == .systemLarge ? 8 : 16)
        .padding([.top, .leading])
        
        if widgetFamily == .systemMedium, let upcomingTrains = entry.upcomingTrains?.prefix(5), upcomingTrains.count > 0 {
          Spacer()
          
          if (isLargeScreen) {
            Spacer()
          }
            
          Divider()
            .frame(width: 1.0, height: 135)
            .background(Color.gray)
            .opacity(0.3)

          Spacer()
          VStack(alignment: .leading) {
            Spacer()
            
            Text(entry.isTomorrow ? "TOMORROW" : "UPCOMING")
              .preferredFont(size: 12)
              .fontWeight(.semibold)
              .foregroundColor(.gray)
              .padding(.bottom, -1)
            
            
            ForEach(upcomingTrains) { train in
              HStack(alignment: .firstTextBaseline) {
                Text(train.departureTime)
                  .foregroundColor(.white)
                  .font(.system(size: 13, weight: .semibold))
                  .frame(minWidth: 42.5, alignment: .leading)
                  .padding(.trailing, -2)
                
                Text(train.arrivalTime)
                  .foregroundColor(.gray)
                  .font(.system(size: 13, weight: .semibold))
                  .frame(minWidth: 40, alignment: .leading)
              }.opacity(0.7).padding(.bottom, -2)
            }
            
            Spacer().padding(.bottom, upcomingTrains.count > 3 ? 0 : 16)

          }.padding([.top, .bottom], 8)
        }
        
        Spacer()
        
      }
      .if(widgetFamily == .systemLarge) {
        $0.frame(height: 170)
      }
      .if(widgetFamily == .systemLarge) {
        $0.background(WidgetBackground(stationId: entry.origin.id, height: 170).frame(height: 170))
      }
      
      if (widgetFamily == .systemLarge) {
        WidgetLargeScheduleView(upcomingTrains: entry.upcomingTrains ?? [], status: entry.status)
      }
    }
    .if(widgetFamily != .systemLarge) {
      $0.widgetBackground(WidgetBackground(stationId: entry.origin.id))
    }
    .if(widgetFamily == .systemLarge) {
      $0.widgetBackground(Color(UIColor.secondarySystemBackground))
    }
  }
}


import SwiftUI
import WidgetKit

struct BetterRailWidgetView: View {
  var entry: TrainDetail

  var body: some View {
    // Opens the watch app on this route (MainView.favoriteRoute(from:))
    AccessoryEntryView(entry: entry)
      .widgetURL(
        entry.status == .unconfigured
          ? nil : URL(string: "widget://route?originId=\(entry.origin.id)&destinationId=\(entry.destination.id)"))
  }
}

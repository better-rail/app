import BetterRailKit
import SwiftUI
import WidgetKit

let accessoryWidgetFamilies: [WidgetFamily] = [.accessoryCircular, .accessoryInline, .accessoryRectangular]

struct BetterRailWidgetView: View {
    var entry: TrainDetail
    @Environment(\.widgetFamily) var widgetFamily

    var isExtraLarge: Bool {
        if #available(iOS 27.0, *) { return widgetFamily == .systemExtraLargePortrait }
        return false
    }

    /// `WidgetHelpers.iosFamilyProperties`' names (RN's `RNBetterRail.getInstalledWidgets`)
    var familyName: String {
        if isExtraLarge { return "extraLargePortrait" }
        switch widgetFamily {
        case .systemSmall: return "small"
        case .systemMedium: return "medium"
        case .systemLarge: return "large"
        case .accessoryCircular: return "accessoryCircular"
        case .accessoryInline: return "accessoryInline"
        case .accessoryRectangular: return "accessoryRectangular"
        default: return "unknown"
        }
    }

    /// No link without stations: a tap just opens the app
    var deepLinkURL: URL? {
        guard entry.isConfigured else { return nil }
        return WidgetHelpers.widgetURL(
            originId: entry.origin.id, destinationId: entry.destination.id, family: familyName)
    }

    var body: some View {
        if accessoryWidgetFamilies.contains(widgetFamily) {
            AccessoryEntryView(entry: entry)
                .widgetURL(deepLinkURL)
        } else {
            Group {
                if isExtraLarge {
                    WidgetExtraLargeView(entry: entry)
                } else {
                    WidgetEntryView(entry: entry)
                }
            }
            .widgetURL(deepLinkURL)
        }
    }
}

import SwiftUI
import WidgetKit

@main
struct BetterRailWidgetBundle: WidgetBundle {
    init() { RouteWidgetReload.afterUpdate() }

    var body: some Widget {
        BetterRailWidget()
        BetterRailLiveActivity()
    }
}

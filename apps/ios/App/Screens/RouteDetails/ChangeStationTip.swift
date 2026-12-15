import BetterRailUI
import SwiftUI
import TipKit

/// Points out the change-station button on route details' change card, which many riders never find. Shows from the
/// second time route details opens with a change station to pick, until the rider closes it or uses the button.
struct ChangeStationTip: Tip {
    /// Route details opened on a route whose change station the rider could swap
    static let routeOpened = Tips.Event(id: "changeStationRouteOpened")

    var rules: [Rule] {
        #Rule(Self.routeOpened) { $0.donations.count >= 2 }
    }

    var title: Text { Text(verbatim: Localized.string("routeDetails.changeStation")) }
    var message: Text? { Text(verbatim: Localized.string("routeDetails.changeStationHint")) }
}

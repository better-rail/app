import BetterRailKit
import Intents

/// RN's `RNBetterRail.donateRouteIntent`: tells Siri the rider searched this route, so it can suggest the shortcut.
/// Station names follow the language the app launched in, as the RN module reads them.
enum RouteIntentDonation {
    static func donate(originId: String, destinationId: String, stations: Stations) {
        guard let origin = stations[originId], let destination = stations[destinationId] else { return }
        let language = AppLanguage.launched
        let intent = RouteIntent()
        intent.origin = INStation(identifier: originId, display: origin.name(in: language))
        intent.destination = INStation(identifier: destinationId, display: destination.name(in: language))
        INInteraction(intent: intent, response: nil).donate { _ in }
    }
}

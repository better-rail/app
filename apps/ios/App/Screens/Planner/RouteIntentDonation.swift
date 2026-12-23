import AppIntents
import BetterRailKit
import Intents

/// Tells Siri the rider searched this route, so it can suggest it. Siri knows of its own runs, but not of searches made
/// in the app or from the widget.
enum RouteIntentDonation {
    static func donate(originId: String, destinationId: String, stations: Stations, language: AppLanguage) {
        guard let origin = stations[originId], let destination = stations[destinationId] else { return }
        if #available(iOS 27.3, *) {
            donateTrainTimes(
                from: StationEntity(origin, language: language), to: StationEntity(destination, language: language))
        }
        // RN's `RNBetterRail.donateRouteIntent`: iOS before 27.3, and the widget, which is configured with this intent
        let intent = RouteIntent()
        intent.origin = INStation(identifier: originId, display: origin.name(in: language))
        intent.destination = INStation(identifier: destinationId, display: destination.name(in: language))
        INInteraction(intent: intent, response: nil).donate { error in
            if let error { print("RouteIntent donation failed: \(error)") }
        }
    }

    /// Without the searched time: a suggestion to repeat the search would ask for trains on a day that has passed
    @available(iOS 27.3, *)
    private static func donateTrainTimes(from origin: StationEntity, to destination: StationEntity) {
        let intent = GetTrainTimesIntent()
        intent.origin = origin
        intent.destination = destination
        Task {
            do {
                _ = try await IntentDonationManager.shared.donate(intent: intent)
            } catch {
                print("Get Train Times donation failed: \(error)")
            }
        }
    }
}

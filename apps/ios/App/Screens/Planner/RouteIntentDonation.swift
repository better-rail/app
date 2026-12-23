import AppIntents
import BetterRailKit

/// Tells Siri the rider searched this route, so it can suggest it. Siri knows of its own runs, but not of searches made
/// in the app or from the widget.
enum RouteIntentDonation {
    static func donate(originId: String, destinationId: String, stations: Stations, language: AppLanguage) {
        guard let origin = stations[originId], let destination = stations[destinationId] else { return }
        if #available(iOS 27.3, *) {
            donateTrainTimes(
                from: StationEntity(origin, language: language), to: StationEntity(destination, language: language))
        }
        donateWidget(
            from: RouteStationEntity(origin, language: language), to: RouteStationEntity(destination, language: language))
    }

    /// The widget's own intent: iOS compares it with the widgets' configuration, to suggest the widget in a Smart Stack
    private static func donateWidget(from origin: RouteStationEntity, to destination: RouteStationEntity) {
        Task {
            do {
                let intent = RouteConfigurationIntent(origin: origin, destination: destination)
                _ = try await IntentDonationManager.shared.donate(intent: intent)
            } catch {
                print("Widget donation failed: \(error)")
            }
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

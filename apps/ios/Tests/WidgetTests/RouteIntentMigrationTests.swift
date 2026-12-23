import Foundation
import Testing

@testable import BetterRail

/// The system moves a placed widget's SiriKit `RouteIntent` onto the App Intent that names it, parameter by parameter.
/// A renamed parameter or class compiles, but loses the stations people chose.
struct RouteIntentMigrationTests {
    /// The App Intents metadata the system reads, in each bundle that has the widget's intent
    @Test(arguments: [
        "", "PlugIns/BetterRailWidget.appex/",
        "Watch/BetterRailWatch.app/PlugIns/BetterRailWidgetWatch.appex/",
    ])
    func metadataNamesTheSiriKitIntentAndItsParameters(bundle: String) throws {
        let url = Bundle.main.bundleURL.appending(path: bundle + "Metadata.appintents/extract.actionsdata")
        let metadata = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let actions = try #require(metadata["actions"] as? [String: [String: Any]])
        let action = try #require(actions.values.first { $0["customIntentClassName"] as? String == "RouteIntent" })
        let parameters = try #require(action["parameters"] as? [[String: Any]])
        #expect(parameters.compactMap { $0["name"] as? String } == ["origin", "destination", "label"])
    }

    /// `INStation` identifiers are station ids
    @Test func findsAStationByItsSiriKitIdentifier() {
        let stations = RouteStationQuery().entities(for: ["4600", "680", "0"])
        #expect(stations.map(\.id) == ["4600", "680"])
        #expect(stations.allSatisfy { !$0.name.isEmpty })
    }

    /// A default in a placed widget means its own station didn't load, so the widget mustn't show it as the rider's route
    @Test func tellsADefaultFromAStoredStation() throws {
        let origin = try #require(OriginQuery().defaultResult())
        let destination = try #require(DestinationQuery().defaultResult())
        let stored = RouteStationQuery().entities(for: [origin.id, destination.id])
        #expect(!RouteConfigurationIntent(origin: stored[0], destination: stored[1]).lostItsStation)
        #expect(RouteConfigurationIntent(origin: origin, destination: stored[1]).lostItsStation)
        #expect(RouteConfigurationIntent(origin: stored[0], destination: destination).lostItsStation)
        #expect(!RouteConfigurationIntent().lostItsStation)
    }

    @Test func offersEveryStationByName() {
        let names = RouteStationQuery().suggestedEntities().map(\.name)
        #expect(names.count > 60)
        #expect(names == names.sorted())
    }
}

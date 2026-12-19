import Foundation
import Testing

@testable import BetterRailKit

struct BusLinksTests {
    private let stop = BusStop(code: "42220", name: "Hadera West", distance: 123, lat: 32.438802, lon: 34.900417)
    private let unplaced = BusStop(code: "1", name: "Nowhere")

    private func line(routeId: String? = "12240", endsAt end: (Double, Double)? = (32.462767, 35.058217)) -> BusLine {
        let departure = BusDeparture(
            lineId: "18:60א:1", routeId: routeId, line: "60א", destination: "Kidma", destinationLat: end?.0,
            destinationLon: end?.1, stopCode: "42220", time: 0)
        return BusLine(id: "18:60א:1", line: "60א", destination: "Kidma", stopCode: "42220", departures: [departure])
    }

    private func links(_ urls: [URL]) -> [String] { urls.map(\.absoluteString) }

    @Test func aStopOpensItsPlaceOrTheApp() {
        #expect(
            links(BusLinks.stop(stop, in: .moovit, language: .hebrew)) == [
                "moovit://nearby?lat=32.438802&lon=34.900417&partner_id=betterrail",
                "https://moovit.com/?to=Hadera%20West&tll=32.438802_34.900417&metroId=1&lang=he",
            ])
        #expect(
            links(BusLinks.stop(stop, in: .busNearby, language: .english))
                == ["https://busnearby.co.il/@32.438802,34.900417,18"])
        #expect(
            links(BusLinks.stop(stop, in: .googleMaps, language: .english)) == [
                "comgooglemaps://?q=32.438802,34.900417&center=32.438802,34.900417",
                "https://www.google.com/maps/search/?api=1&query=32.438802,34.900417",
            ])
        // No public link for a stop: the app, or its store page
        #expect(links(BusLinks.stop(stop, in: .egg, language: .english)) == ["https://egg.hopon.co/"])
        #expect(links(BusLinks.stop(stop, in: .ravPass, language: .english)) == ["https://app.ravpass.co.il/"])
        #expect(links(BusLinks.stop(unplaced, in: .moovit, language: .english)) == ["https://moovit.com/"])
    }

    @Test func aLineOpensByItsRouteIdOrAsATripToItsLastStop() {
        #expect(
            links(BusLinks.line(line(), from: stop, in: .busNearby, language: .hebrew))
                == ["https://busnearby.co.il/route/1:12240"])
        #expect(
            links(BusLinks.line(line(), from: stop, in: .googleMaps, language: .hebrew)) == [
                "comgooglemaps://?saddr=32.438802,34.900417&daddr=32.462767,35.058217&directionsmode=transit",
                "https://www.google.com/maps/dir/?api=1&origin=32.438802,34.900417&destination=32.462767,35.058217&travelmode=transit",
            ])
        #expect(
            links(BusLinks.line(line(), from: stop, in: .moovit, language: .english)) == [
                "moovit://directions?dest_lat=32.462767&dest_lon=35.058217&dest_name=Kidma&orig_lat=32.438802&orig_lon=34.900417&orig_name=Hadera%20West&auto_run=true&partner_id=betterrail",
                "https://moovit.com/?to=Kidma&tll=32.462767_35.058217&metroId=1&lang=en",
            ])
        #expect(links(BusLinks.line(line(), from: stop, in: .egg, language: .hebrew)) == ["https://egg.hopon.co/"])
    }

    @Test func aLineWithoutWhatALinkNeedsOpensItsStop() {
        #expect(
            links(BusLinks.line(line(routeId: nil), from: stop, in: .busNearby, language: .hebrew))
                == ["https://busnearby.co.il/@32.438802,34.900417,18"])
        #expect(
            links(BusLinks.line(line(endsAt: nil), from: stop, in: .googleMaps, language: .hebrew)).last
                == "https://www.google.com/maps/search/?api=1&query=32.438802,34.900417")
        // A saved line that isn't running has no stop either
        let idle = BusLine(id: "18:60א:1", line: "60א", destination: "Kidma", stopCode: "", departures: [])
        #expect(links(BusLinks.line(idle, from: nil, in: .busNearby, language: .hebrew)) == ["https://busnearby.co.il/"])
        #expect(links(BusLinks.line(idle, from: nil, in: .moovit, language: .hebrew)) == ["https://moovit.com/"])
    }

    @Test func pickerMatchesInstalledTransitApps() {
        #expect(TransitAppPicker.resolve(installed: [], preferred: .moovit) == .hidden)
        #expect(TransitAppPicker.resolve(installed: [.busNearby], preferred: nil) == .direct(.busNearby))
        #expect(TransitAppPicker.resolve(installed: [.busNearby], preferred: .moovit) == .direct(.busNearby))
        #expect(
            TransitAppPicker.resolve(installed: [.busNearby, .googleMaps], preferred: nil)
                == .menu(preferred: nil, apps: [.busNearby, .googleMaps]))
        #expect(
            TransitAppPicker.resolve(installed: [.busNearby, .googleMaps], preferred: .googleMaps)
                == .menu(preferred: .googleMaps, apps: [.busNearby, .googleMaps]))
        // A saved choice that was uninstalled is ignored until the rider picks again
        #expect(
            TransitAppPicker.resolve(installed: [.busNearby, .googleMaps], preferred: .moovit)
                == .menu(preferred: nil, apps: [.busNearby, .googleMaps]))
    }

    @Test func everyAppHasItsQueryScheme() {
        #expect(
            TransitApp.allCases.map(\.urlScheme) == ["moovit", "busnearby", "comgooglemaps", "egg", "hopon"])
    }
}

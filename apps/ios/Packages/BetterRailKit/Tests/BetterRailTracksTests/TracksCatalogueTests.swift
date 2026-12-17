import Foundation
import Testing

@testable import BetterRailTracks

@Suite struct TracksCatalogueTests {
    @Test func theShippedPairReadsAndAMismatchedOneDoesNot() throws {
        let network = try #require(TracksCatalogue.shipped("railway-network"))
        let serviceLines = try #require(TracksCatalogue.shipped("service-lines"))
        #expect(TracksCatalogue.reads(network: network, serviceLines: serviceLines))

        // Paths laid over other tracks
        var other = try #require(try JSONSerialization.jsonObject(with: serviceLines) as? [String: Any])
        other["network"] = "another day's tracks"
        #expect(!TracksCatalogue.reads(network: network, serviceLines: try JSONSerialization.data(withJSONObject: other)))
        #expect(!TracksCatalogue.reads(network: Data("{}".utf8), serviceLines: serviceLines))
    }

    @Test func theTracksInUseAreTheBundledOnesUntilADownloadIsNamed() {
        #expect(RailwayNetwork.current?.timestamp == RailwayNetwork.bundled?.timestamp)
        #expect(ServiceLines.current?.lines.map(\.id) == ServiceLines.bundled?.lines.map(\.id))
    }
}

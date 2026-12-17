import Foundation
import Testing

@testable import BetterRailTracks

struct RailwayNetworkTests {
    let network = RailwayNetwork.bundled!

    @Test func pathFollowsTheCoastAroundTheHeadland() throws {
        // Haifa - Bat Galim → Haifa - Hof HaKarmel: a straight line would cut across Carmel's tip
        let path = try #require(network.path(from: 2200, to: 2300))
        #expect(path.count > 100)
        #expect(path.first == network.trackCoordinate(ofStation: 2200))
        #expect(path.last == network.trackCoordinate(ofStation: 2300))
        #expect(path.contains { $0.latitude > 32.825 && $0.longitude < 34.968 })
        #expect(path.contains { (32.805...32.815).contains($0.latitude) && $0.longitude < 34.958 })
        #expect(network.path(from: 2300, to: 2200) == path.reversed())
    }

    @Test func stationOffTheNetworkHasNoPath() {
        #expect(network.trackCoordinate(ofStation: 999_999) == nil)
        #expect(network.path(from: 2200, to: 999_999) == nil)
    }

    @Test func easternRailwayStationsAreOnTheirTrack() throws {
        // Hadera - East → Rosh Ha'Ayin - North, down the Eastern Railway rather than around by the coast
        let path = try #require(network.path(from: 3900, to: 8800))
        #expect(path.allSatisfy { $0.longitude > 34.92 })
    }

    @Test func stationIsReachedOnWhicheverPlatformTrackTheRouteTakes() throws {
        // HaShalom → HaHagana: the track nearest HaHagana's pin is the one for Holon, which a train from the north
        // could only reach by running on to Lod's and back. About 2.3 km apart, as the crow flies.
        let path = try #require(network.path(from: 4600, to: 4900))
        let meters = zip(path, path.dropFirst()).reduce(0.0) { sum, pair in
            let x = (pair.1.longitude - pair.0.longitude) * 111_320 * cos(pair.0.latitude * .pi / 180)
            return sum + hypot(x, (pair.1.latitude - pair.0.latitude) * 111_320)
        }
        #expect(meters < 2_800)
    }

    @Test func lineJoinsSegmentsOnceAndBridgesOnlyTheMissingPair() throws {
        let first = try #require(network.path(from: 2300, to: 2200))
        let second = try #require(network.path(from: 2200, to: 2100))
        let given = TrackCoordinate(latitude: 0, longitude: 0)
        let offNetwork = TrackCoordinate(latitude: 32.45, longitude: 35.02)
        let line = network.line(through: [(2300, given), (2200, given), (2100, given), (999_999, offNetwork)])
        #expect(line == first + second.dropFirst() + [offNetwork])
    }
}

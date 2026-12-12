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
        #expect(network.path(from: 2200, to: 999_999) == nil)
        // Hadera - East: listed, but its Eastern Railway track isn't active yet
        #expect(network.trackCoordinate(ofStation: 3900) == nil)
        #expect(network.path(from: 3900, to: 3700) == nil)
    }

    @Test func lineJoinsSegmentsOnceAndBridgesOnlyTheMissingPair() throws {
        let first = try #require(network.path(from: 2300, to: 2200))
        let second = try #require(network.path(from: 2200, to: 2100))
        let given = TrackCoordinate(latitude: 0, longitude: 0)
        let offNetwork = TrackCoordinate(latitude: 32.45, longitude: 35.02)
        let line = network.line(through: [(2300, given), (2200, given), (2100, given), (3900, offNetwork)])
        #expect(line == first + second.dropFirst() + [offNetwork])
    }
}

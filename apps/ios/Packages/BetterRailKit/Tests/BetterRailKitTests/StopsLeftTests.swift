import Foundation
import Testing

@testable import BetterRailKit

/// The shared ride fixture: 1 -> (10, 11) -> 2, then 2 -> (20) -> 3
struct StopsLeftTests {
    @Test func countsAcrossTheChange() throws {
        let route = try RideFixture.route(departingIn: 10)
        #expect(route.stopsLeft(nextStationId: 1, status: .waitForTrain) == 5)
        #expect(route.stopsLeft(nextStationId: 11, status: .inTransit) == 4)
        #expect(route.stopsLeft(nextStationId: 2, status: .inTransit) == 3)
        #expect(route.stopsLeft(nextStationId: 2, status: .inExchange) == 2)
        #expect(route.stopsLeft(nextStationId: 3, status: .arrived) == 0)
    }
}

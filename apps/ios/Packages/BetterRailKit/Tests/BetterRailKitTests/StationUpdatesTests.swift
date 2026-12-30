import Foundation
import Testing

@testable import BetterRailKit

/// What a station's card shows of what was announced
struct StationUpdatesTests {
    private func update(_ id: String, stations: [String]?, notices: [String]?) throws -> ServiceUpdate {
        let words = #"{"he": "א", "en": "A", "ru": "", "ar": ""}"#
        func field(_ name: String, _ values: [String]?) -> String { values.map { #""\#(name)": \#($0),"# } ?? "" }
        let json = """
            {"id": "\(id)", "status": "current", "prominent": false, "title": \(words), "summary": \(words), "details": [],
             "lineIds": [], "closures": [], "closedStationIds": [], \(field("stationIds", stations)) \(field("noticeIds", notices))
             "validity": {"from": "2026-12-22T00:00:00", "to": null}}
            """
        return try JSONDecoder().decode(ServiceUpdate.self, from: Data(json.utf8))
    }

    private func notice(_ id: String) -> StationNotice {
        StationNotice(id: id, header: id, content: "", type: "Permanent")
    }

    @Test func aChangeStandsInForTheNoticeItWasReadFrom() throws {
        let entrance = try update("entrance", stations: ["680"], notices: ["n1"])
        let elsewhere = try update("elsewhere", stations: ["2800"], notices: ["n3"])
        let navon = StationUpdates("680", updates: [entrance, elsewhere], notices: [notice("n1"), notice("vouchers")])
        #expect(navon.updates.map(\.id) == ["entrance"])
        #expect(navon.notices.map(\.id) == ["vouchers"])
        // Israel Railways put the notice on the airport's page too
        let airport = StationUpdates("8600", updates: [entrance, elsewhere], notices: [notice("n1")])
        #expect(airport.updates.map(\.id) == ["entrance"] && airport.notices.isEmpty)
    }

    @Test func ofANoticeReadAsSeveralChangesAStationHasItsOwn() throws {
        let updates = [
            try update("navon", stations: ["680"], notices: ["n1"]), try update("binyamina", stations: ["2800"], notices: ["n1"]),
            try update("everywhere", stations: [], notices: ["n1"]),
        ]
        let navon = StationUpdates("680", updates: updates, notices: [notice("n1")])
        #expect(navon.updates.map(\.id) == ["navon", "everywhere"] && navon.notices.isEmpty)
    }

    @Test func anOlderServerLeavesTheNotices() throws {
        let entrance = try update("entrance", stations: nil, notices: nil)
        #expect(StationUpdates("680", updates: [entrance], notices: [notice("n1")]).notices.map(\.id) == ["n1"])
        #expect(StationUpdates("680", updates: nil).updates.isEmpty)
    }
}

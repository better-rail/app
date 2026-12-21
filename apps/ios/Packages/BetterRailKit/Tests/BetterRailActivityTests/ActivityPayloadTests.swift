import BetterRailKit
import Foundation
import Testing

@testable import BetterRailActivity

typealias ContentState = BetterRailActivityAttributes.ContentState

/// An APNs body as apps/api posts it
private struct Push<APS: Decodable>: Decodable {
    let aps: APS
}

/// The push-to-start `aps`, as ActivityKit reads it
private struct StartAPS: Decodable {
    let timestamp: Int
    let event: String
    let inputPushToken: Int
    let contentState: ContentState
    let attributesType: String
    let attributes: BetterRailActivityAttributes
    let staleDate: Int

    enum CodingKeys: String, CodingKey {
        case timestamp, event, attributes
        case inputPushToken = "input-push-token"
        case contentState = "content-state"
        case attributesType = "attributes-type"
        case staleDate = "stale-date"
    }
}

/// An update or end event's `aps`
private struct UpdateAPS: Decodable {
    let timestamp: Int
    let event: String
    let contentState: ContentState
    /// Unix seconds; the end event sends `false`
    let staleDate: Int?
    let dismissalDate: Int
    let alert: Alert?

    struct Alert: Decodable {
        let title: String
        let body: String
    }

    enum CodingKeys: String, CodingKey {
        case timestamp, event, alert
        case contentState = "content-state"
        case staleDate = "stale-date"
        case dismissalDate = "dismissal-date"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = try container.decode(Int.self, forKey: .timestamp)
        event = try container.decode(String.self, forKey: .event)
        contentState = try container.decode(ContentState.self, forKey: .contentState)
        staleDate = try? container.decode(Int.self, forKey: .staleDate)
        dismissalDate = try container.decode(Int.self, forKey: .dismissalDate)
        alert = try container.decodeIfPresent(Alert.self, forKey: .alert)
    }
}

/// The JSON object, with the nulls the server sends dropped (Swift leaves a nil optional out)
private func jsonObject(_ data: Data) throws -> Any {
    func dropNulls(_ value: Any) -> Any {
        if let dictionary = value as? [String: Any] {
            return dictionary.filter { !($0.value is NSNull) }.mapValues(dropNulls)
        }
        if let array = value as? [Any] { return array.map(dropNulls) }
        return value
    }
    return dropNulls(try JSONSerialization.jsonObject(with: data))
}

struct ServerPayloadTests {
    @Test func pushToStartDecodesIntoTheAttributes() throws {
        let aps = try JSONDecoder().decode(Push<StartAPS>.self, from: Fixture.data("live-activity-push-to-start")).aps

        #expect(aps.event == "start")
        #expect(aps.inputPushToken == 1)
        #expect(aps.attributesType == String(describing: BetterRailActivityAttributes.self))
        #expect(aps.contentState == ContentState(delay: 3, nextStationId: 2300, status: .waitForTrain))
        // The attributes count from 2001, the envelope's dates from 1970
        #expect(aps.attributes.activityStartDate == Date(timeIntervalSince1970: TimeInterval(aps.timestamp)))
        #expect(aps.staleDate == aps.timestamp + 3 * 3600)

        let attributes = aps.attributes
        #expect(attributes.scheduleId == "0b8d6c3e-1f2a-4b5c-9d8e-7f6a5b4c3d2e")
        #expect(attributes.frequentPushesEnabled)
        #expect(attributes.originStationId == 2300)
        #expect(attributes.destinationStationId == 680)
        #expect(attributes.viaStationId == 3700)
        #expect(attributes.trainNumbers == [131, 7031])
        #expect(attributes.departureTime == "2026-11-15T07:45:00")
        #expect(attributes.route.trains.map(\.delay) == [3, 0])
        #expect(attributes.route.trains[1].trainPosition == nil)
        #expect(attributes.route.trains.map(\.routeStations) == [
            [ActivityRouteStation(stationId: 4600, arrivalTime: "08:55", platform: 1)],
            [ActivityRouteStation(stationId: 680, arrivalTime: "09:31", platform: 1)],
        ])
    }

    /// The app's own activities must read like the server's: same keys and values, nil left out where the server sends null
    @Test func attributesEncodeAsTheServerBuildsThem() throws {
        let data = try Fixture.data("live-activity-push-to-start")
        let aps = try JSONDecoder().decode(Push<StartAPS>.self, from: data).aps
        let server = try #require((jsonObject(data) as? [String: Any])?["aps"] as? [String: Any])

        let attributes = try jsonObject(JSONEncoder().encode(aps.attributes))
        #expect(NSDictionary(dictionary: try #require(attributes as? [String: Any])) == server["attributes"] as? NSDictionary)
        let state = try jsonObject(JSONEncoder().encode(aps.contentState))
        #expect(NSDictionary(dictionary: try #require(state as? [String: Any])) == server["content-state"] as? NSDictionary)
    }

    /// The states apps/api's `buildNotifications` sends along the fixture ride (2300 → 3700 change → 680)
    @Test(arguments: [
        ("live-activity-update-wait-for-train", ContentState(delay: 3, nextStationId: 2300, status: .waitForTrain, platform: 2)),
        ("live-activity-update-in-transit", ContentState(delay: 5, nextStationId: 2800, status: .inTransit)),
        ("live-activity-update-get-off", ContentState(delay: 5, nextStationId: 3700, status: .getOff)),
        ("live-activity-update-in-exchange", ContentState(delay: 2, nextStationId: 3700, status: .inExchange, platform: 5)),
    ])
    func updateDecodesIntoTheContentState(fixture: String, expected: ContentState) throws {
        let aps = try JSONDecoder().decode(Push<UpdateAPS>.self, from: Fixture.data(fixture)).aps
        #expect(aps.event == "update")
        #expect(aps.contentState == expected)
        #expect(aps.staleDate == aps.timestamp + 135)
        // Unix seconds: 09:31 Israel time, plus the delay and 3 minutes
        let arrival = try #require(IsraelTime.date(fromAPI: "2026-11-15T09:31:00"))
        #expect(aps.dismissalDate == Int(arrival.timeIntervalSince1970) + (expected.delay + 3) * 60)
    }

    @Test func arrivalEndsTheActivity() throws {
        let data = try Fixture.data("live-activity-end-arrived")
        let aps = try JSONDecoder().decode(Push<UpdateAPS>.self, from: data).aps
        #expect(aps.event == "end")
        #expect(aps.contentState == ContentState(delay: 2, nextStationId: 680, status: .arrived))
        let server = try #require((jsonObject(data) as? [String: Any])?["aps"] as? [String: Any])
        #expect(server["stale-date"] as? Bool == false)
    }
}

struct ActivityRouteTests {
    private func fixtureRoutes() throws -> (routes: [RouteItem], travels: [Data]) {
        let data = try Fixture.data("rail-api-travels")
        let response = try JSONDecoder().decode(RailAPI.SearchResponse.self, from: data)
        let day = try #require(IsraelTime.day(fromAPI: "2026-12-13"))
        let routes = RouteNormalization.routes(
            from: try #require(response.result?.travels), requestDay: day, stations: try Stations.current.get()
        )
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let travels = try #require((json["result"] as? [String: Any])?["travels"] as? [Any])
        return (routes, try travels.map { try JSONSerialization.data(withJSONObject: $0) })
    }

    /// `prepareDataForLiveActivities` undoes route-api.ts's normalization, so the widget's `Route` decoder sees the
    /// rail API's own travel: the conversion must equal decoding that travel directly.
    @Test func conversionMatchesTheRailAPITravel() throws {
        let (routes, travels) = try fixtureRoutes()
        #expect(routes.count == travels.count)

        for (route, travel) in zip(routes, travels) {
            var route = route
            route.viaStationId = "4600"
            var expected = try JSONDecoder().decode(ActivityRoute.self, from: travel)
            expected.viaStationId = "4600"
            #expect(ActivityRoute(route) == expected)
        }
        #expect(ActivityRoute(routes[1]).trains.map(\.delay) == [4, 0])
    }

    /// A position without a delay stays unknown in the payload, as RN hands it over; the delay reads it as 0
    @Test func unknownDelayStaysOptional() throws {
        let travel = Data(#"{"trainNumber":1,"orignStation":1600,"destinationStation":3100,"arrivalTime":"2026-12-13T02:01:00","departureTime":"2026-12-13T00:54:00","trainPosition":{"calcDiffMinutes":null}}"#.utf8)
        let position = try JSONDecoder().decode(RailAPI.Train.self, from: travel).trainPosition
        #expect(position?.calcDiffMinutes == nil)

        var route = try fixtureRoutes().routes[1]
        route.trains[0].trainPosition = position
        let train = ActivityRoute(route).trains[0]
        #expect(train.trainPosition == ActivityTrainPosition(calcDiffMinutes: nil))
        #expect(train.delay == 0)
    }

    /// A 4-train route with a long last leg stays over 4 KB even trimmed (as in RN), so only the shrinking is pinned
    @Test func trimmingKeepsOnlyEachTrainsLastStop() throws {
        let route = ActivityRoute(try fixtureRoutes().routes[0])
        #expect(route.trains.count == 4)
        let attributes = { (route: ActivityRoute) in
            try JSONEncoder().encode(BetterRailActivityAttributes(activityStartDate: .now, route: route, scheduleId: "id"))
        }

        let trimmed = route.trimmedForActivity()
        #expect(try attributes(route).count - attributes(trimmed).count > 3000)
        #expect(trimmed.trains.map(\.routeStations) == route.trains.compactMap { $0.routeStations.last.map { [$0] } })

        var restored = trimmed
        for index in restored.trains.indices { restored.trains[index].routeStations = route.trains[index].routeStations }
        #expect(restored == route)
    }
}

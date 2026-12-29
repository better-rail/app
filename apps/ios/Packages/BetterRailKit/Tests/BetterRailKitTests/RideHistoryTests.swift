import Foundation
import Testing

@testable import BetterRailKit

/// `RideHistoryTest.kt`
struct RideHistoryTests {
    private func minutes(_ minutes: Int) throws -> Date { try RideFixture.now().addingRideMinutes(minutes) }

    /// The two-leg fixture, with the last train's arrival forecast; nil for a route without live data
    private func route(arrivalDelay: Double?) throws -> RouteItem {
        var route = try RideFixture.route(departingIn: 10)
        for index in route.trains.indices {
            route.trains[index].delay = 0
            route.trains[index].trainPosition = nil
            route.trains[index].etaDiffTimes = nil
        }
        if let arrivalDelay { route.trains[1].etaDiffTimes = [EtaDiffTime(stationId: 3, difMin: arrivalDelay)] }
        return route
    }

    @Test func aRideKeepsItsTrainsStationsAndSchedule() throws {
        let route = try route(arrivalDelay: 4)
        let ride = RideRecord(id: "ride-1", route: route, delaysAt: try minutes(0), source: .manual, startedAt: try minutes(0))
        #expect(ride.legs.map(\.trainNumber) == [100, 200])
        #expect(ride.legs.map(\.originStationId) == [1, 2] && ride.legs.map(\.destinationStationId) == [2, 3])
        #expect(ride.legs.map(\.stopStationIds) == [[10, 11], [20]])
        #expect(ride.legs[0].departureTime == route.departureTime && ride.legs[1].arrivalTime == route.arrivalTime)
        #expect(ride.legs[1].arrivalDelay == 4)
        #expect(ride.end == nil)
    }

    /// Without live data the app shows a train as on time; the history must not count it as punctual
    @Test func anUnknownDelayIsNotZero() throws {
        let ride = RideRecord(id: "ride-1", route: try route(arrivalDelay: nil), delaysAt: try minutes(0))
        #expect(ride.legs.allSatisfy { $0.arrivalDelay == nil && $0.departureDelay == nil && $0.arrivalDelayAt == nil })

        var onTime = try route(arrivalDelay: nil)
        onTime.trains[1].trainPosition = TrainPosition(calcDiffMinutes: 0)
        #expect(RideRecord(id: "ride-1", route: onTime, delaysAt: try minutes(0)).legs[1].arrivalDelay == 0)
    }

    @Test func theNewestKnownDelayWinsInAnyOrder() throws {
        let early = RideRecord(id: "ride-1", route: try route(arrivalDelay: 1), delaysAt: try minutes(0), source: .manual)
        let late = RideRecord(id: "ride-1", route: try route(arrivalDelay: 7), delaysAt: try minutes(60), end: .arrived)
        // The day's trains no longer list the ride's delay
        let blank = RideRecord(id: "ride-1", route: try route(arrivalDelay: nil), delaysAt: try minutes(300))
        for order in [[early, late, blank], [blank, late, early], [late, early, blank]] {
            var history = RideHistory()
            order.forEach { history.record($0) }
            let ride = try #require(history.rides.first)
            #expect(history.rides.count == 1)
            #expect(try ride.legs[1].arrivalDelay == 7 && ride.legs[1].arrivalDelayAt == minutes(60))
            #expect(ride.source == .manual && ride.end == .arrived)
        }
    }

    @Test func anEndedRideIsNeverReopenedOrEndedTwice() throws {
        let route = try route(arrivalDelay: nil)
        var history = RideHistory()
        history.record(RideRecord(id: "ride-1", route: route, delaysAt: nil, end: .stopped, stoppedAt: try minutes(20)))
        history.record(RideRecord(id: "ride-1", route: route, delaysAt: nil, source: .manual, startedAt: try minutes(0)))
        history.record(RideRecord(id: "ride-1", route: route, delaysAt: nil, end: .stopped, stoppedAt: try minutes(90)))
        history.recordArrival(rideId: "ride-1", delay: 3)
        let ride = try #require(history.rides.first)
        #expect(try ride.end == .stopped && ride.stoppedAt == minutes(20) && ride.startedAt == minutes(0))
        #expect(ride.reportedArrivalDelay == 3)
    }

    /// The server says 0 when it has no live data, so its word is kept next to the forecasts and never replaces one; a
    /// forecast read after the arrival doesn't replace it either
    @Test func theServersArrivalDelayIsKeptApartFromForecasts() throws {
        let start = RideRecord(id: "ride-1", route: try route(arrivalDelay: 6), delaysAt: try minutes(0))
        let later = RideRecord(id: "ride-1", route: try route(arrivalDelay: 2), delaysAt: try minutes(80))
        var history = RideHistory()
        history.record(start)
        history.recordArrival(rideId: "ride-1", delay: 0)
        #expect(history.rides[0].legs[1].arrivalDelay == 6 && history.rides[0].reportedArrivalDelay == 0)
        history.record(later)
        #expect(history.rides[0].legs[1].arrivalDelay == 2 && history.rides[0].reportedArrivalDelay == 0)
    }

    /// Once the train left the boarding station, only its forecast for the next ones may remain
    @Test func theDepartureDelayOutlivesItsForecast() throws {
        var before = try route(arrivalDelay: nil)
        before.trains[1].etaDiffTimes = [EtaDiffTime(stationId: 2, difMin: 5)]
        let boarding = RideRecord(id: "ride-1", route: before, delaysAt: try minutes(10))
        let riding = RideRecord(id: "ride-1", route: try route(arrivalDelay: nil), delaysAt: try minutes(30))
        #expect(boarding.legs[1].departureDelay == 5)
        #expect(!boarding.isCovered(by: riding))
        #expect(riding.isCovered(by: boarding))
        for order in [[boarding, riding], [riding, boarding]] {
            var history = RideHistory()
            order.forEach { history.record($0) }
            #expect(history.rides[0].legs[1].departureDelay == 5)
        }
    }

    /// The train's current delay is only taken for a station it hasn't been through
    @Test func theTrainsLaterDelayIsntTheBoardingOne() throws {
        var riding = try route(arrivalDelay: 12)
        riding.trains[1].delay = 12
        riding.trains[1].trainPosition = TrainPosition(calcDiffMinutes: 12)
        // The API lists forecasts for the stations ahead only
        #expect(RideRecord(id: "ride-1", route: riding, delaysAt: try minutes(0)).legs[1].departureDelay == nil)
        // No station forecasts at all: known until the train left
        riding.trains[1].etaDiffTimes = nil
        let departure = riding.trains[1].departureTime
        func departureDelay(seenAfter minutes: Int) -> Int? {
            RideRecord(id: "ride-1", route: riding, delaysAt: departure.addingRideMinutes(minutes)).legs[1].departureDelay
        }
        #expect(departureDelay(seenAfter: 5) == 12)
        #expect(departureDelay(seenAfter: 20) == nil)
    }

    @Test func aCancellationNoLongerListedIsntCovered() throws {
        var cancelled = try route(arrivalDelay: 3)
        cancelled.trains[0].isCancelled = true
        let seen = RideRecord(id: "ride-1", route: cancelled, delaysAt: try minutes(0))
        #expect(!seen.isCovered(by: RideRecord(id: "ride-1", route: try route(arrivalDelay: 3), delaysAt: try minutes(5))))
        // Only the forecast changed: nothing to write
        let onTime = RideRecord(id: "ride-1", route: try route(arrivalDelay: 3), delaysAt: try minutes(0))
        #expect(onTime.isCovered(by: RideRecord(id: "ride-1", route: try route(arrivalDelay: 9), delaysAt: try minutes(5))))
    }

    /// Siri's rides register as the server's before the app hears the rider asked for them
    @Test func aRideTheRiderAskedForIsManual() throws {
        let route = try route(arrivalDelay: nil)
        var history = RideHistory()
        history.record(RideRecord(id: "ride-1", route: route, delaysAt: nil, source: .automatic))
        history.record(RideRecord(id: "ride-1", route: route, delaysAt: nil, source: .manual))
        history.record(RideRecord(id: "ride-1", route: route, delaysAt: nil, source: .automatic))
        #expect(history.rides.map(\.source) == [.manual])
    }

    @Test func anArrivalOfAnUnknownRideAddsNothing() throws {
        var history = RideHistory()
        history.recordArrival(rideId: "ride-1", delay: 3)
        #expect(history.rides.isEmpty)
    }
}

@MainActor
struct RideHistoryStoreTests {
    private func ride(_ id: String, end: RideRecord.End? = nil) throws -> RideRecord {
        RideRecord(id: id, route: try RideFixture.route(departingIn: 10), delaysAt: nil, source: .manual, end: end)
    }

    @Test func ridesAreReadAndWrittenWithoutLoadingFirst() async throws {
        let directory = try ScratchDirectory()
        defer { directory.remove() }
        let first = RideHistoryStore(directory: directory.url)
        #expect(first.status == .notLoaded)
        first.record(try ride("ride-1"))
        first.record(try ride("ride-1", end: .stopped))
        await first.settle()
        try await first.save()

        // The next launch
        let second = RideHistoryStore(directory: directory.url)
        second.record(try ride("ride-2"))
        await second.settle()
        #expect(second.rides.map(\.id) == ["ride-1", "ride-2"])
        #expect(second.rides[0].end == .stopped)
    }

    @Test func aResetDropsWhatWasRecordedBeforeIt() async throws {
        let directory = try ScratchDirectory()
        defer { directory.remove() }
        let seeded = RideHistoryStore(directory: directory.url)
        seeded.record(try ride("old"))
        await seeded.settle()
        try await seeded.save()

        // Recorded by the reset's own stop of the live ride: still waiting for the file when it's erased
        let store = RideHistoryStore(directory: directory.url)
        store.record(try ride("ride-1", end: .stopped))
        try await store.reset()
        await store.settle()
        try await store.save()
        #expect(store.rides.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: directory.url.appending(path: RideHistoryStore.fileName).path))

        store.record(try ride("ride-2"))
        await store.settle()
        #expect(store.rides.map(\.id) == ["ride-2"])
    }

    @Test func aRideRecordedWhileTheFileCantBeReadIsKept() async throws {
        let directory = try ScratchDirectory()
        defer { directory.remove() }
        let file = directory.url.appending(path: RideHistoryStore.fileName)
        let seeded = RideHistoryStore(directory: directory.url)
        seeded.record(try ride("old"))
        await seeded.settle()
        try await seeded.save()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)

        let store = RideHistoryStore(directory: directory.url)
        store.record(try ride("ride-1"))
        await store.settle()
        #expect(store.status == .unavailable)

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        store.retry()
        await store.settle()
        #expect(store.rides.map(\.id) == ["old", "ride-1"])
    }

    @Test func aFailedWriteIsWrittenAgain() async throws {
        let directory = try ScratchDirectory()
        defer { directory.remove() }
        let store = RideHistoryStore(directory: directory.url)
        await store.load()
        try directory.setPermissions(0o555)
        store.record(try ride("ride-1"))
        await store.settle()
        await #expect(throws: (any Error).self) { try await store.save() }

        try directory.setPermissions(0o755)
        store.retry()
        await store.settle()
        try await store.save()
        let reread = RideHistoryStore(directory: directory.url)
        await reread.load()
        #expect(reread.rides.map(\.id) == ["ride-1"])
    }
}

import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

/// A wall-clock time in Israel
private func israel(_ string: String) -> Date {
    IsraelTime.date(fromAPI: string)!
}

private func ride(_ id: String, via: Int? = nil) -> RecurringRide {
    RecurringRide(
        id: id, originId: 680, destinationId: 9600, viaStationId: via, departureTime: "07:39", days: [0, 1, 2, 3, 4],
        leadMinutes: 15, mode: .auto
    )
}

private func once(_ id: String, date: String) -> RecurringRide {
    var ride = ride(id)
    ride.days = []
    ride.date = date
    return ride
}

private let trip = RecurringTrip(originId: 680, destinationId: 9600, departureTime: "07:39")

struct RecurringRidesTests {
    @Test func aRouteThroughAViaStationIsADifferentRideFromTheDirectOne() {
        let state = RecurringRidesState(rides: [ride("direct"), ride("via", via: 3700)])
        #expect(state.findRide(trip)?.id == "direct")
        #expect(
            state.findRide(
                RecurringTrip(originId: 680, destinationId: 9600, viaStationId: 3700, departureTime: "07:39"))?.id
                == "via")
        #expect(
            state.findRide(
                RecurringTrip(originId: 680, destinationId: 9600, viaStationId: 4600, departureTime: "07:39")) == nil)
    }

    @Test func theRouteMenuShowsTheOneTimeRideOnItsDateTheWeeklyRideOnOtherDates() {
        let state = RecurringRidesState(rides: [ride("weekly"), once("once", date: "2026-11-17")])
        #expect(state.findRide(trip, date: "2026-11-17")?.id == "once")
        #expect(state.findRide(trip, date: "2026-11-18")?.id == "weekly")
    }

    // A save that picks the wrong ride leaves two rides of a kind, and the train starts twice
    @Test func aSaveReplacesTheRideOfTheKindAndDatePicked() {
        let state = RecurringRidesState(rides: [ride("weekly"), once("once", date: "2026-11-17")])
        #expect(state.rideToSaveOver(trip, date: "2026-11-17")?.id == "once")
        #expect(RecurringRidesState(rides: [ride("weekly")]).rideToSaveOver(trip, date: "2026-11-17") == nil)
        #expect(state.rideToSaveOver(trip)?.id == "weekly")
    }

    @Test func aOneTimeRideIsPastOnceItsTrainLeft() {
        let oneTime = once("once", date: "2026-11-17")
        #expect(!oneTime.isPastOneTimeRide(at: israel("2026-11-17T07:38")))
        #expect(oneTime.isPastOneTimeRide(at: israel("2026-11-17T07:39")))
        #expect(!ride("weekly").isPastOneTimeRide(at: israel("2027-01-01T00:00")))
    }

    @Test func departedOneTimeRidesAreDroppedOnLoadAndDontHoldAPlace() {
        let now = israel("2026-11-17T08:00")
        let saved = [once("left", date: "2026-11-17"), once("later", date: "2026-11-18"), ride("weekly")]
        #expect(RecurringRidesState(loading: saved, now: now).rides.map(\.id) == ["later", "weekly"])

        var full = RecurringRidesState(
            rides: [once("left", date: "2026-11-17")] + (1..<RecurringRidesState.maxRides).map { ride("r\($0)") })
        full.save(ride("new"), now: now)
        #expect(full.rides.count == RecurringRidesState.maxRides)
        #expect(full.rides.last?.id == "new")
        // At the limit, another new ride is left out
        full.save(ride("extra"), now: now)
        #expect(!full.rides.contains { $0.id == "extra" })

        var unchanged = RecurringRidesState(rides: [ride("weekly")])
        let changed = unchanged.pruneExpired(now: now)
        #expect(!changed)
    }
}

@MainActor
struct RecurringRideSaveTests {
    @Test func aSecondSaveOfANewRideReplacesTheFirstRatherThanAddingAnother() async throws {
        let directory = try ScratchDirectory()
        defer { directory.remove() }
        let store = RecurringRidesStore(directory: directory.url)
        await store.load()
        // Both taps opened with no ride for the trip; the second looks again once the first saved
        #expect(store.state.rideToReplace(saved: nil, trip: trip, date: nil) == nil)
        try await store.saveDurably(ride("first"))
        #expect(store.state.rideToReplace(saved: nil, trip: trip, date: nil)?.id == "first")
        #expect(store.state.rideToReplace(saved: nil, trip: trip, date: "2026-12-20") == nil)

        // A saved ride keeps its id, with its latest changes
        try store.setEnabled(id: "first", false)
        #expect(store.state.rideToReplace(saved: ride("first"), trip: trip, date: nil)?.enabled == false)
    }

    @Test func aSaveThatIsntWrittenFails() async throws {
        let directory = try ScratchDirectory()
        defer { directory.remove() }
        let store = RecurringRidesStore(directory: directory.url)
        await store.load()
        try directory.setPermissions(0o555)
        await #expect(throws: (any Error).self) { try await store.saveDurably(ride("first")) }
    }
}

struct DayAvailabilityTests {
    // Thursday 12 Nov 2026, 15:00
    private let now = israel("2026-11-12T15:00")

    @Test func eachWeekdayLandsOnItsNextDateTodayIncludedAtTheDepartureTime() throws {
        let departures = try #require(DayAvailability.weekdayDepartures(now: now, departureTime: "10:39"))
        let calendar = IsraelTime.calendar
        #expect(departures.map { calendar.component(.weekday, from: $0) - 1 } == [0, 1, 2, 3, 4, 5, 6])
        #expect(calendar.component(.day, from: departures[4]) == 12)
        #expect(calendar.component(.day, from: departures[5]) == 13)
        #expect(calendar.component(.day, from: departures[3]) == 18)
        #expect(calendar.component(.hour, from: departures[0]) == 10)
        #expect(calendar.component(.minute, from: departures[0]) == 39)
    }

    @Test func aWeekAheadIsTheSameWeekdaySevenDaysLater() throws {
        let thisWeek = try #require(DayAvailability.weekdayDepartures(now: now, departureTime: "07:00"))
        let nextWeek = try #require(DayAvailability.weekdayDepartures(now: now, departureTime: "07:00", weeksAhead: 1))
        #expect(IsraelTime.calendar.dateComponents([.day], from: thisWeek[5], to: nextWeek[5]).day == 7)
    }

    @Test func aTrainMatchesWithinFiveMinutesEitherWay() {
        let departureAt = israel("2026-11-15T10:39")
        let at = { (minutes: Double) in departureAt.addingTimeInterval(minutes * 60) }
        #expect(DayAvailability.hasTrainAround([at(-5)], departureAt: departureAt))
        #expect(DayAvailability.hasTrainAround([at(4)], departureAt: departureAt))
        #expect(!DayAvailability.hasTrainAround([at(-6), at(20)], departureAt: departureAt))
        #expect(!DayAvailability.hasTrainAround([], departureAt: departureAt))
    }

    @Test func aDayIsUnavailableOnlyWhenNeitherWeekHasATrainAndUnreadableStaysUnknown() async throws {
        let searches = Mutex<[String]>([])
        // Sunday 15 Nov: no train this week, one the next. Monday 16 Nov: none either week. Tuesday: the search fails.
        let availability = DayAvailability { _, _, date, hour, _ in
            searches.withLock { $0.append("\(date) \(hour)") }
            switch date {
            case "2026-11-22": return [route(departing: israel("2026-11-22T00:20"))]
            case "2026-11-17": throw URLError(.notConnectedToInternet)
            case "2026-11-15", "2026-11-16", "2026-11-23": return []
            default: return [route(departing: israel("\(date)T00:20"))]
            }
        }
        let days = await availability.availability(
            originId: "3700", destinationId: "2300", departureTime: "00:20", viaStationId: nil, now: now
        )
        #expect(days == [true, false, nil, true, true, true, true])
        // Past midnight the search starts at the day's beginning
        #expect(searches.withLock { $0.contains("2026-11-15 00:00") })
    }

    private func route(departing departure: Date) -> RouteItem {
        let train = Train(
            trainNumber: 1, originStationId: 3700, destinationStationId: 2300, departureTime: departure,
            departureTimeString: "", arrivalTime: departure.addingTimeInterval(3600), arrivalTimeString: "",
            originPlatform: 1,
            destinationPlatform: 1
        )
        return RouteItem(
            departureTime: departure, departureTimeString: "", arrivalTime: train.arrivalTime, arrivalTimeString: "",
            trains: [train]
        )
    }
}

struct RecurringRideReminderTests {
    @Test func findsTheReminderInAPushPayloadAndInLocalNotificationData() {
        let reminder = RecurringRideReminder(
            recurringRideId: "r1", originId: 3700, destinationId: 3500,
            departureAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        // The server sends every value as a string, beside `aps`
        let push: [AnyHashable: Any] = [
            "aps": ["alert": [:] as [String: Any]], "type": "recurring-ride", "recurringRideId": "r1",
            "originId": "3700",
            "destinationId": "3500", "departureAt": "1700000000000",
        ]
        #expect(RecurringRideReminder.find(in: push) == reminder)
        #expect(RecurringRideReminder.shouldPresent(payload: push))

        let nested: [AnyHashable: Any] = [
            "content": [
                "data": [
                    "type": "recurring-ride", "recurringRideId": "r1", "originId": 3700, "destinationId": 3500,
                    "departureAt": 1_700_000_000_000,
                ]
            ]
        ]
        #expect(RecurringRideReminder.find(in: nested) == reminder)

        let liveRide: [AnyHashable: Any] = ["content": ["data": ["type": "live-ride"]]]
        #expect(RecurringRideReminder.find(in: liveRide) == nil)
        #expect(!RecurringRideReminder.shouldPresent(payload: liveRide))
        // A reminder missing its route isn't one
        #expect(
            RecurringRideReminder.find(
                in: ["type": "recurring-ride", "recurringRideId": "r1", "originId": "x"] as [AnyHashable: Any]) == nil)
    }
}

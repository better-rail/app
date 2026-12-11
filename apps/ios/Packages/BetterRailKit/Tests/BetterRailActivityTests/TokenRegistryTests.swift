import BetterRailKit
import Foundation
import Testing

@testable import BetterRailActivity

struct TokenRegistryTests {
    private let key = "liveActivityRegistrations"

    /// What RN's `ActivityRegistrationStore` wrote: activity ID → { rideId, token }
    @Test func restoresTheRNFormatSoARelaunchDoesntStartASecondRide() async throws {
        try await withDefaults { defaults in
            defaults.set(["A": ["rideId": "ride-1", "token": "aa"], "B": ["token": "bb"]], forKey: key)
            let registry = TokenRegistry(store: ActivityRegistrationStore(defaults: defaults))

            #expect(await registry.rideId(activityId: "A") == "ride-1")
            #expect(await registry.activityId(rideId: "ride-1") == "A")
            // An entry without a ride ID is dropped
            #expect(await registry.isKnown(activityId: "B") == false)

            #expect(await registry.registerToken(activityId: "A", token: "aa") == .nothing)
            #expect(await registry.registerToken(activityId: "A", token: "cc") == .updateToken(rideId: "ride-1"))
            // `token` stays the one the server has, so an RN build reads it as before
            let stored = try #require(defaults.dictionary(forKey: key) as? [String: [String: String]])
            #expect(stored == ["A": ["rideId": "ride-1", "token": "aa", "pendingToken": "cc"]])

            await registry.tokenUpdated(activityId: "A", token: "cc", succeeded: true)
            #expect(defaults.dictionary(forKey: key) as? [String: [String: String]] == ["A": ["rideId": "ride-1", "token": "cc"]])
        }
    }

    /// A rotation the server didn't take is sent again on the next token event, and after a relaunch
    @Test func failedRotationIsRetried() async {
        await withDefaults { defaults in
            defaults.set(["A": ["rideId": "ride-1", "token": "aa"]], forKey: key)
            let registry = TokenRegistry(store: ActivityRegistrationStore(defaults: defaults))
            #expect(await registry.registerToken(activityId: "A", token: "bb") == .updateToken(rideId: "ride-1"))
            // A replay while it's being sent isn't sent twice
            #expect(await registry.registerToken(activityId: "A", token: "bb") == .nothing)
            await registry.tokenUpdated(activityId: "A", token: "bb", succeeded: false)
            #expect(await registry.registerToken(activityId: "A", token: "bb") == .updateToken(rideId: "ride-1"))
            await registry.tokenUpdated(activityId: "A", token: "bb", succeeded: false)

            let relaunched = TokenRegistry(store: ActivityRegistrationStore(defaults: defaults))
            #expect(await relaunched.registerToken(activityId: "A", token: "bb") == .updateToken(rideId: "ride-1"))
            await relaunched.tokenUpdated(activityId: "A", token: "bb", succeeded: true)
            #expect(await relaunched.registerToken(activityId: "A", token: "bb") == .nothing)
        }
    }

    @Test func savesOnlyStartedRides() async {
        await withDefaults { defaults in
            let registry = TokenRegistry(store: ActivityRegistrationStore(defaults: defaults))
            await registry.track(activityId: "A")
            #expect(await registry.registerToken(activityId: "A", token: "aa") == .startRide)
            #expect(defaults.dictionary(forKey: key) == nil)

            #expect(await registry.setRideId(activityId: "A", rideId: "ride-1", sentToken: "aa") == "aa")
            #expect(defaults.dictionary(forKey: key) as? [String: [String: String]] == ["A": ["rideId": "ride-1", "token": "aa"]])

            await registry.delete(activityId: "A")
            #expect(defaults.dictionary(forKey: key) as? [String: [String: String]] == [:])
        }
    }

    @Test func pruneDropsGoneActivitiesButKeepsStartsInFlight() async {
        await withDefaults { defaults in
            defaults.set(["gone": ["rideId": "ride-1", "token": "aa"], "here": ["rideId": "ride-2", "token": "bb"]], forKey: key)
            let registry = TokenRegistry(store: ActivityRegistrationStore(defaults: defaults))
            await registry.track(activityId: "starting")

            await registry.prune(keeping: ["here"])

            #expect(await registry.isKnown(activityId: "gone") == false)
            #expect(await registry.rideId(activityId: "here") == "ride-2")
            #expect(await registry.isKnown(activityId: "starting"))
            #expect(defaults.dictionary(forKey: key) as? [String: [String: String]] == ["here": ["rideId": "ride-2", "token": "bb"]])
        }
    }

    /// A token that rotates while the start request is in flight is sent once the ride ID arrives, not as a second start
    @Test func rotationDuringTheStartRequestWaitsForTheRideId() async {
        await withDefaults { defaults in
            let registry = TokenRegistry(store: ActivityRegistrationStore(defaults: defaults))
            await registry.track(activityId: "A")
            #expect(await registry.registerToken(activityId: "A", token: "aa") == .startRide)
            #expect(await registry.registerToken(activityId: "A", token: "bb") == .nothing)
            #expect(await registry.setRideId(activityId: "A", rideId: "ride-1", sentToken: "aa") == "bb")
            // The start sends "bb" itself; "cc" rotates again
            #expect(await registry.registerToken(activityId: "A", token: "bb") == .nothing)
            #expect(await registry.registerToken(activityId: "A", token: "cc") == .updateToken(rideId: "ride-1"))
        }
    }

    /// An activity that ended mid-start: its late ride ID is reported so the server ride is ended, and a late token
    /// can't start an orphan ride
    @Test func endedActivityTakesNoMoreTokensOrRideIds() async {
        await withDefaults { defaults in
            let registry = TokenRegistry(store: ActivityRegistrationStore(defaults: defaults))
            await registry.track(activityId: "A")
            _ = await registry.registerToken(activityId: "A", token: "aa")
            await registry.delete(activityId: "A")

            #expect(await registry.setRideId(activityId: "A", rideId: "ride-1", sentToken: "aa") == nil)
            #expect(await registry.registerToken(activityId: "A", token: "bb") == .nothing)
            #expect(await registry.isKnown(activityId: "A"))
            #expect(await registry.awaitRideId(activityId: "A", timeout: 1) == .ended)
        }
    }

    @Test func awaitRideIdReportsTheFailureOrTimesOut() async {
        await withDefaults { defaults in
            let registry = TokenRegistry(store: ActivityRegistrationStore(defaults: defaults))
            await registry.track(activityId: "failed")
            _ = await registry.registerToken(activityId: "failed", token: "aa")
            await registry.markFailed(activityId: "failed", failure: .rejected(status: 500, reason: "ride_in_past"))
            #expect(
                await registry.awaitRideId(activityId: "failed", timeout: 1) == .failed(.rejected(status: 500, reason: "ride_in_past"))
            )

            await registry.track(activityId: "noToken")
            #expect(await registry.awaitRideId(activityId: "noToken", timeout: 0.1) == .timedOut(hadToken: false))
            // Timing out drops the activity, so a ride ID landing later ends the server ride
            #expect(await registry.setRideId(activityId: "noToken", rideId: "ride-2", sentToken: "aa") == nil)

            await registry.track(activityId: "noAnswer")
            _ = await registry.registerToken(activityId: "noAnswer", token: "bb")
            #expect(await registry.awaitRideId(activityId: "noAnswer", timeout: 0.1) == .timedOut(hadToken: true))
        }
    }
}

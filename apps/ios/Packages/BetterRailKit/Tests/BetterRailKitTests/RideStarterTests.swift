import Foundation
import Testing

@testable import BetterRailKit

/// A fresh store directory, removed after the test
struct ScratchDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: "scratch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// 0o555 makes every write fail, as the atomic write can't create its temporary file
    func setPermissions(_ permissions: Int) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }

    func remove() {
        try? setPermissions(0o755)
        try? FileManager.default.removeItem(at: url)
    }
}

@MainActor
struct RideStarterTests {
    private func store(_ directory: ScratchDirectory) async -> LiveRideStore {
        let store = LiveRideStore(directory: directory.url)
        await store.load()
        return store
    }

    @Test func aSecondStartIsRejectedWhileTheFirstRegisters() async throws {
        let directory = try ScratchDirectory()
        defer { directory.remove() }
        let store = await store(directory)
        let starter = RideStarter(store: store)
        let first = try RideFixture.route(departingIn: 10)
        let second = try RideFixture.route(departingIn: 70)

        let start = try #require(try starter.begin(first))
        #expect(try starter.begin(second) == nil)
        #expect(store.ride.route == first && starter.isStarting)

        #expect(starter.finish(start, rideId: "ride-1") == .started)
        #expect(store.ride.id == "ride-1" && store.ride.route == first && store.ride.rideCount == 1)
        #expect(!starter.isStarting)
        // A ride is on: the screen stops it first
        #expect(try starter.begin(second) == nil)
    }

    @Test func aLateResultCantLandOnARideThatReplacedItsStart() async throws {
        let directory = try ScratchDirectory()
        defer { directory.remove() }
        let store = await store(directory)
        let starter = RideStarter(store: store)
        let route = try RideFixture.route(departingIn: 10)
        let adopted = try RideFixture.route(departingIn: 70)

        // A push-started ride adopted meanwhile: neither the success nor the failure touches it
        let start = try #require(try starter.begin(route))
        try store.update {
            $0.id = "adopted"
            $0.route = adopted
        }
        #expect(starter.finish(start, rideId: "late") == .superseded)
        #expect(store.ride.id == "adopted" && store.ride.route == adopted && store.ride.rideCount == 0)

        try store.update {
            $0.id = nil
            $0.route = nil
        }
        let failing = try #require(try starter.begin(route))
        try store.update {
            $0.id = "adopted"
            $0.route = adopted
        }
        #expect(starter.fail(failing))
        #expect(store.ride.id == "adopted" && store.ride.route == adopted)

        // Erased by "Delete Local Data"
        try await store.reset()
        let erased = try #require(try starter.begin(route))
        try await store.reset()
        #expect(starter.finish(erased, rideId: "late") == .superseded)
        #expect(store.ride.id == nil && store.ride.route == nil)
    }

    @Test func aStartTheAppWasKilledInIsDroppedAtLaunch() async throws {
        let directory = try ScratchDirectory()
        defer { directory.remove() }
        let route = try RideFixture.route(departingIn: 10)
        let killed = await store(directory)
        _ = try RideStarter(store: killed).begin(route)
        try await killed.save()

        let relaunched = await store(directory)
        #expect(relaunched.ride.route == route && relaunched.ride.id == nil)
        RideStarter(store: relaunched).discardUnfinished()
        #expect(relaunched.ride.route == nil)

        // A started ride, or one starting now, stays
        try relaunched.update {
            $0.id = "ride-1"
            $0.route = route
        }
        RideStarter(store: relaunched).discardUnfinished()
        #expect(relaunched.ride.route == route)
        try relaunched.update {
            $0.id = nil
            $0.route = nil
        }
        let starter = RideStarter(store: relaunched)
        _ = try starter.begin(route)
        starter.discardUnfinished()
        #expect(relaunched.ride.route == route)
    }
}

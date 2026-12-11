import Foundation
import Testing

@testable import BetterRailKit

/// A store in a fresh temp directory, with its own legacy defaults suite
struct TempAlarmStore {
    let directory: URL
    let suiteName: String

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "arrival-alarm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        suiteName = "arrival-alarm-tests-\(UUID().uuidString)"
    }

    /// A new store on the same directory, as another process opens it
    func store() -> ArrivalAlarmStore {
        ArrivalAlarmStore(directory: directory, legacySuiteName: suiteName)
    }

    var file: URL { directory.appending(path: ArrivalAlarmStore.fileName) }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }
}

struct ArrivalAlarmStoreTests {
    // The instants the fixtures were written with, by the shipping ArrivalAlarm.swift's Codable types
    static let transfer = Date(timeIntervalSince1970: 1_797_141_120)
    static let destination = Date(timeIntervalSince1970: 1_797_143_220)

    @Test func readsTheRecordTheShippingAppWrote() throws {
        let temp = try TempAlarmStore()
        defer { temp.remove() }
        try Fixture.data("arrival-alarm").write(to: temp.file)

        let record = try temp.store().update { $0 }

        #expect(record.intent == 3)
        #expect(record.revision == 5)
        let claimedAt = Date(timeIntervalSince1970: 1_797_140_400)
        #expect(
            record.pending == [
                PendingSystemAlarm(id: try #require(UUID(uuidString: "99999999-8888-4777-8666-555555555555")), intent: 3, claimedAt: claimedAt),
                PendingSystemAlarm(id: try #require(UUID(uuidString: "12345678-1234-4234-8234-123456789ABC")), revision: 5, claimedAt: claimedAt),
            ]
        )
        let state = try #require(record.state)
        #expect(state.rideId == "ride-1")
        #expect(state.alarmId == UUID(uuidString: "6F9619FF-8B86-4D11-B42D-00C04FC964FF"))
        #expect(state.sound == "morning")
        #expect(state.stops.map(\.fireDate) == [Self.transfer, Self.destination])
        #expect(state.stops.map(\.systemAlarmId) == [UUID(uuidString: "11111111-2222-4333-8444-555555555555"), UUID(uuidString: "AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE")])
        #expect(temp.store().nextFireDate(after: Self.transfer) == Self.destination)
        #expect(temp.store().nextFireDate(after: Self.destination) == nil)
    }

    @Test func writesTheShippingFormat() throws {
        let fixture = try Fixture.data("arrival-alarm")
        let record = try JSONDecoder().decode(ArrivalAlarmRecord.self, from: fixture)
        let encoded = try JSONEncoder().encode(record)

        // Dates in seconds since 2001, uppercase UUIDs, nil optionals left out
        let expected = try #require(JSONSerialization.jsonObject(with: fixture) as? NSDictionary)
        #expect(try JSONSerialization.jsonObject(with: encoded) as? NSDictionary == expected)
    }

    @Test func migratesTheLegacyDefaultsKey() throws {
        let temp = try TempAlarmStore()
        defer { temp.remove() }
        let defaults = try #require(UserDefaults(suiteName: temp.suiteName))
        defaults.set(try Fixture.data("arrival-alarm-legacy"), forKey: ArrivalAlarmStore.legacyKey)

        let state = try #require(temp.store().load())

        #expect(state.rideId == "ride-0")
        #expect(state.sound == nil)
        #expect(state.stops.map(\.fireDate) == [Self.destination])
        #expect(defaults.data(forKey: ArrivalAlarmStore.legacyKey) == nil)
        // Moved into the file, which wins from now on
        let saved = try JSONDecoder().decode(ArrivalAlarmRecord.self, from: Data(contentsOf: temp.file))
        #expect(saved == ArrivalAlarmRecord(state: state))
    }

    @Test func anUnreadableRecordIsNotAnEmptyOne() throws {
        let temp = try TempAlarmStore()
        defer { temp.remove() }
        try Data("{\"state\":".utf8).write(to: temp.file)

        #expect(throws: ArrivalAlarmStore.StoreError.unreadable) { try temp.store().update { $0 } }
        #expect(temp.store().load() == nil)

        // A change that replaces the whole alarm starts over
        try temp.store().update(replacingUnreadable: true) { $0.intent += 1 }
        #expect(try temp.store().update { $0 } == ArrivalAlarmRecord(intent: 1))
    }

    @Test func twoStoresOnTheSameFileDontLoseUpdates() async throws {
        let temp = try TempAlarmStore()
        defer { temp.remove() }
        let app = temp.store()
        let ext = temp.store()

        await withTaskGroup { group in
            for store in [app, ext] {
                group.addTask {
                    for _ in 0..<50 { _ = try? store.update { $0.intent += 1 } }
                }
            }
        }

        #expect(try app.update { $0.intent } == 100)
    }
}

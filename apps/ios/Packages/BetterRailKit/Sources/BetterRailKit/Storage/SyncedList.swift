import Foundation

/// A value kept as a sync-ready record, under a stable id
public protocol SyncRecordValue: Codable, Sendable, Hashable {
    var syncID: String { get }
}

/// A record for a future sync: when it last changed, and a tombstone (`value` nil) once deleted, so a sync can tell a
/// delete from a record it never saw.
public struct SyncedRecord<Value: SyncRecordValue>: Codable, Sendable, Hashable {
    public var id: String
    public var updatedAt: Date
    public var value: Value?

    public init(id: String, updatedAt: Date, value: Value?) {
        self.id = id
        self.updatedAt = updatedAt
        self.value = value
    }

    public var isDeleted: Bool { value == nil }
}

/// An ordered list of records: live ones in the rider's order, then tombstones.
public struct SyncedList<Value: SyncRecordValue>: Codable, Sendable, Hashable {
    public var records: [SyncedRecord<Value>]

    public init(records: [SyncedRecord<Value>] = []) {
        self.records = records
    }

    public init(values: [Value], at now: Date) {
        self.init()
        setValues(values, at: now)
    }

    public var values: [Value] { records.compactMap(\.value) }

    /// Makes `newValues` the live list, in that order. A new or changed value is stamped `now`, a dropped one becomes a
    /// tombstone; the first of two values with one id wins.
    public mutating func setValues(_ newValues: [Value], at now: Date) {
        let existing = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var live: [SyncedRecord<Value>] = []
        for value in newValues where seen.insert(value.syncID).inserted {
            if let record = existing[value.syncID], record.value == value {
                live.append(record)
            } else {
                live.append(SyncedRecord(id: value.syncID, updatedAt: now, value: value))
            }
        }
        let tombstones = records.filter { !seen.contains($0.id) }.map {
            $0.isDeleted ? $0 : SyncedRecord(id: $0.id, updatedAt: now, value: nil)
        }
        records = live + tombstones
    }

    /// Appends the imported values whose id this list never held, live or deleted, so an import can't bring back what
    /// the rider deleted or overwrite what they changed.
    public func merging(_ imported: [Value], at now: Date) -> SyncedList {
        let known = Set(records.map(\.id))
        var merged = self
        merged.setValues(values + imported.filter { !known.contains($0.syncID) }, at: now)
        return merged
    }
}

import Foundation
import Observation

extension Voucher: SyncRecordValue {
    public var syncID: String { confirmationCode }
}

/// What `vouchers.json` holds
public struct StoredVouchers: Codable, Sendable, Hashable {
    public var vouchers: SyncedList<Voucher>
    /// The last phone number used to book, prefilled next time
    public var phone: String
    /// The rider set or cleared the phone in this app, so an import can't bring RN's back
    public var phoneEdited: Bool

    public init(vouchers: SyncedList<Voucher> = SyncedList(), phone: String = "", phoneEdited: Bool = false) {
        self.vouchers = vouchers
        self.phone = phone
        self.phoneEdited = phoneEdited
    }

    private enum CodingKeys: String, CodingKey { case vouchers, phone, phoneEdited }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        vouchers = try container.decode(SyncedList<Voucher>.self, forKey: .vouchers)
        phone = try container.decode(String.self, forKey: .phone)
        phoneEdited = try container.decodeIfPresent(Bool.self, forKey: .phoneEdited) ?? false
    }
}

/// The rider's Jerusalem vouchers (`useVouchersStore`). Each is kept until a day after its train arrives.
@MainActor
@Observable
public final class VouchersStore: PersistentStore {
    public static let fileName = "vouchers.json"

    @ObservationIgnored public let storage: FileBackedStore<StoredVouchers>
    @ObservationIgnored private let now: @Sendable () -> Date
    /// Ordered vouchers not on disk yet: kept in memory so a failed write never loses the QR ticket
    public private(set) var unsaved: [Voucher] = []

    public init(directory: URL?, now: @escaping @Sendable () -> Date = Date.init) {
        storage = FileBackedStore(
            file: VersionedFile(directory: directory, name: Self.fileName, schema: StoreSchema(version: 1)),
            initial: StoredVouchers(),
            prepare: { stored in
                let now = now()
                stored.vouchers.setValues(stored.vouchers.values.filter { $0.isKept(at: now) }, at: now)
            })
        self.now = now
    }

    public static func appGroup() -> VouchersStore { VouchersStore(directory: AppGroup.containerURL) }

    public var state: VouchersState {
        VouchersState(vouchers: storage.value.vouchers.values, phone: storage.value.phone)
    }
    /// The stored vouchers, then the ordered ones not on disk yet
    public var vouchers: [Voucher] {
        let stored = storage.value.vouchers.values
        let codes = Set(stored.map(\.confirmationCode))
        return stored + unsaved.filter { !codes.contains($0.confirmationCode) }
    }
    public var phone: String { storage.value.phone }

    public func voucher(confirmationCode: String) -> Voucher? {
        vouchers.first { $0.confirmationCode == confirmationCode }
    }

    public func isUnsaved(confirmationCode: String) -> Bool {
        unsaved.contains { $0.confirmationCode == confirmationCode }
    }

    public func add(_ voucher: Voucher) throws {
        try change { $0.add(voucher) }
    }

    /// Keeps a voucher Israel Rail issued and waits until it's on disk. When that fails it stays in `vouchers` until
    /// `saveUnsaved()` writes it: the order went through, so it's never ordered again.
    public func addOrdered(_ voucher: Voucher) async throws {
        if !isUnsaved(confirmationCode: voucher.confirmationCode) { unsaved.append(voucher) }
        try await saveUnsaved()
    }

    /// Writes the ordered vouchers a failed write left in memory, loading the store first if it couldn't be read
    public func saveUnsaved() async throws {
        guard !unsaved.isEmpty else { return }
        if status != .ready { await load() }
        let stored = Set(storage.value.vouchers.values.map(\.confirmationCode))
        let missing = unsaved.filter { !stored.contains($0.confirmationCode) }
        if !missing.isEmpty { try change { $0.vouchers += missing } }
        try await save()
        let written = Set(missing.map(\.confirmationCode)).union(stored)
        unsaved.removeAll { written.contains($0.confirmationCode) }
    }

    /// Forgets the unsaved vouchers ("Delete Local Data")
    public func discardUnsaved() {
        unsaved = []
    }

    public func remove(confirmationCode: String) throws {
        unsaved.removeAll { $0.confirmationCode == confirmationCode }
        try change { $0.remove(confirmationCode: confirmationCode) }
    }

    public func setPhone(_ phone: String) throws {
        try storage.update { stored in
            guard stored.phone != phone else { return }
            stored.phone = phone
            stored.phoneEdited = true
        }
    }

    /// RN's `root.vouchers`. After a native change it's merged by confirmation code, RN's phone fills in only one the
    /// rider never set or cleared here, and vouchers a day past arrival are dropped.
    @discardableResult
    public func importLegacy(_ legacy: VouchersState) async throws -> ImportOutcome {
        let now = now()
        let pruned = legacy.pruned(at: now)
        let imported = StoredVouchers(vouchers: SyncedList(values: pruned.vouchers, at: now), phone: pruned.phone)
        return try await storage.importLegacy(imported) { native, imported in
            var merged = native
            merged.vouchers = native.vouchers.merging(imported.vouchers.values, at: now)
            merged.vouchers.setValues(merged.vouchers.values.filter { $0.isKept(at: now) }, at: now)
            if !merged.phoneEdited && merged.phone.isEmpty { merged.phone = imported.phone }
            return merged
        }
    }

    private func change(_ body: (inout VouchersState) -> Void) throws {
        let now = now()
        try storage.update { stored in
            var state = VouchersState(vouchers: stored.vouchers.values, phone: stored.phone)
            body(&state)
            stored.vouchers.setValues(state.vouchers, at: now)
            stored.phone = state.phone
        }
    }
}

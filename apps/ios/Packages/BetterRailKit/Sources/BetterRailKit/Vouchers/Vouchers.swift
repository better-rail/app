import Foundation

/// A booked Jerusalem entry voucher (`models/vouchers/vouchers.ts`).
public struct Voucher: Sendable, Codable, Hashable {
    public var confirmationCode: String
    public var trainNumber: Int
    /// yyyy-MM-dd, as Israel Rail keys the train
    public var departureDate: String
    public var departureTime: Date
    public var arrivalTime: Date
    public var fromStationId: Int
    public var toStationId: Int
    public var passengers: Int
    public var phone: String
    public var createdAt: Date

    public init(
        confirmationCode: String, trainNumber: Int, departureDate: String, departureTime: Date, arrivalTime: Date,
        fromStationId: Int, toStationId: Int, passengers: Int, phone: String, createdAt: Date
    ) {
        self.confirmationCode = confirmationCode
        self.trainNumber = trainNumber
        self.departureDate = departureDate
        self.departureTime = departureTime
        self.arrivalTime = arrivalTime
        self.fromStationId = fromStationId
        self.toStationId = toStationId
        self.passengers = passengers
        self.phone = phone
        self.createdAt = createdAt
    }

    /// Kept a day past arrival (Israel's clock), in case the rider is asked for it after the trip.
    public func isKept(at now: Date) -> Bool {
        let keptUntil =
            IsraelTime.calendar.date(byAdding: .day, value: 1, to: arrivalTime)
            ?? arrivalTime.addingTimeInterval(86_400)
        return keptUntil > now
    }
}

/// The train a voucher is ordered for: Israel Rail keys it by train number, date and station pair.
public struct VoucherTrip: Sendable, Hashable {
    public var trainNumber: Int
    /// yyyy-MM-dd
    public var departureDate: String
    public var fromStationId: Int
    public var toStationId: Int

    public init(trainNumber: Int, departureDate: String, fromStationId: Int, toStationId: Int) {
        self.trainNumber = trainNumber
        self.departureDate = departureDate
        self.fromStationId = fromStationId
        self.toStationId = toStationId
    }
}

/// The rider's vouchers and the last phone number used to book (`VouchersState`).
public struct VouchersState: Sendable, Codable, Hashable {
    public var vouchers: [Voucher]
    /// Prefilled next time
    public var phone: String

    public init(vouchers: [Voucher] = [], phone: String = "") {
        self.vouchers = vouchers
        self.phone = phone
    }

    public mutating func add(_ voucher: Voucher) {
        vouchers.append(voucher)
    }

    public mutating func remove(confirmationCode: String) {
        vouchers.removeAll { $0.confirmationCode == confirmationCode }
    }

    /// Drops vouchers a day past arrival, as `hydrateVouchersStore` does on load.
    public func pruned(at now: Date) -> VouchersState {
        VouchersState(vouchers: vouchers.filter { $0.isKept(at: now) }, phone: phone)
    }

    /// Adds `other`'s vouchers this state lacks (by confirmation code) and its phone when this one has none, then prunes.
    /// What's already here wins, so an import never overwrites a native change.
    public func merging(_ other: VouchersState, at now: Date) -> VouchersState {
        let codes = Set(vouchers.map(\.confirmationCode))
        var merged = self
        merged.vouchers += other.vouchers.filter { !codes.contains($0.confirmationCode) }
        if merged.phone.isEmpty { merged.phone = other.phone }
        return merged.pruned(at: now)
    }
}

extension Array where Element == Voucher {
    /// Vouchers the rider holds for a trip, newest first (`findVouchers`). Israel Railways orders them per station
    /// pair, but a voucher on the same train counts when only the non-Navon end differs, e.g. boarding a stop later.
    public func vouchers(for trip: VoucherTrip) -> [Voucher] {
        filter {
            $0.trainNumber == trip.trainNumber && $0.departureDate == trip.departureDate
                // Every trip has Navon on one end, so sharing either end means sharing the Navon one
                && ($0.fromStationId == trip.fromStationId || $0.toStationId == trip.toStationId)
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    /// The next voucher the rider still needs: the earliest one whose train hasn't arrived yet (`findUpcomingVoucher`).
    public func upcomingVoucher(at now: Date) -> Voucher? {
        filter { $0.arrivalTime > now }.min { $0.departureTime < $1.departureTime }
    }
}

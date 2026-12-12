import BetterRailKit
import BetterRailUI
import Foundation
import Observation

/// `use-voucher-availability.ts`: whether a Jerusalem voucher can be booked for a train right now, and how many seats
/// it has left. The config is kept an hour, the seats a minute, as RN's queries.
@MainActor
@Observable
final class VoucherAvailability {
    private(set) var config: VoucherConfig?
    private(set) var capacity: [TrainRemainingCapacity] = []

    func load(_ train: Train?, environment: AppEnvironment) async {
        capacity = []
        guard let train else { return }
        let api = VoucherAPI(language: environment.settings.language)
        let client = environment.queryClient
        config = try? await client.fetch(VoucherConfigKey(), options: QueryOptions(staleTime: 60 * 60)) {
            try await api.getConfig()
        }
        guard isBookable(train, at: .now) else { return }
        let date = VoucherHelpers.voucherDate(departure: train.departureTime)
        let seats = await client.observe(VoucherCapacityKey(date: date), options: QueryOptions(staleTime: 60)) {
            try await api.getRemainingCapacity(date: date)
        }
        for await state in seats {
            if let data = state.data { capacity = data }
        }
    }

    /// The button's state, or nil when it doesn't show: no voucher held, and none to book or sold out
    func state(for train: Train, vouchers: [Voucher]) -> VoucherButtonState? {
        let held = vouchers.vouchers(for: VoucherHelpers.trip(of: train)).first
        let bookable = isBookable(train, at: .now)
        let remaining = bookable ? capacity.first { $0.trainNumber == train.trainNumber }?.remaining : nil
        let isSoldOut = bookable && remaining == 0
        guard held != nil || (bookable && remaining != 0) || isSoldOut else { return nil }
        let lowThreshold = config.map { $0.defaultTrainCapacity * $0.lowCapacityPercent / 100 } ?? 0
        return VoucherButtonState(
            title: Localized.string(VoucherHelpers.titleKey(fromStationId: train.originStationId)),
            bookedPassengers: held?.passengers, isSoldOut: isSoldOut,
            isLow: remaining.map { $0 > 0 && Double($0) <= lowThreshold } ?? false, remaining: remaining)
    }

    // Booking can be switched off with the "jerusalem-vouchers" flag; the flags aren't read natively yet, so it's on
    private func isBookable(_ train: Train, at now: Date) -> Bool {
        guard let config, config.isActive else { return false }
        return VoucherHelpers.isBookable(departure: train.departureTime, arrival: train.arrivalTime, config: config, now: now)
    }
}

private struct VoucherConfigKey: QueryKey {
    typealias Value = VoucherConfig
    static let queryName = "voucherConfig"
}

private struct VoucherCapacityKey: QueryKey {
    typealias Value = [TrainRemainingCapacity]
    static let queryName = "voucherCapacity"
    var date: String
}

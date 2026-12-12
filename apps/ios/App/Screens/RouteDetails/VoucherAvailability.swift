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
    /// The "jerusalem-vouchers" kill switch: off, the button only opens vouchers the rider already holds
    private var isEnabled = true

    /// - Parameter honorsFlag: the route details button follows the kill switch; the passengers step doesn't
    func load(_ train: Train?, environment: AppEnvironment, honorsFlag: Bool = true) async {
        capacity = []
        isEnabled = !honorsFlag || environment.featureFlags.vouchersEnabled
        guard let train, isEnabled else { return }
        let api = VoucherAPI(language: environment.settings.language)
        let client = environment.queryClient
        // Observed, not fetched once, so a failed config retries and refetches on focus as RN's useQuery does
        let configs = await client.observe(VoucherConfigKey(), options: QueryOptions(staleTime: 60 * 60)) {
            try await api.getConfig()
        }
        var seats: Task<Void, Never>?
        defer { seats?.cancel() }
        for await state in configs {
            if let data = state.data { config = data }
            // The seats are observed while the config makes the train bookable (RN's `enabled: isBookable`)
            if !isBookable(train, at: .now) {
                seats?.cancel()
                seats = nil
                capacity = []
            } else if seats == nil {
                seats = Task { await observeCapacity(of: train, api: api, client: client) }
            }
        }
    }

    private func observeCapacity(of train: Train, api: VoucherAPI, client: QueryClient) async {
        let date = VoucherHelpers.voucherDate(departure: train.departureTime)
        let seats = await client.observe(VoucherCapacityKey(date: date), options: QueryOptions(staleTime: 60)) {
            try await api.getRemainingCapacity(date: date)
        }
        for await state in seats {
            guard !Task.isCancelled else { return }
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

    /// Seats left on the train while it's bookable, and whether that's few (the passengers step)
    func seats(for train: Train) -> (remaining: Int?, isLow: Bool) {
        let remaining = isBookable(train, at: .now) ? capacity.first { $0.trainNumber == train.trainNumber }?.remaining : nil
        let lowThreshold = config.map { $0.defaultTrainCapacity * $0.lowCapacityPercent / 100 } ?? 0
        return (remaining, remaining.map { $0 > 0 && Double($0) <= lowThreshold } ?? false)
    }

    /// An order took seats: refetch the day's capacity (`invalidateQueries(voucherCapacityQueryKey(date))`)
    static func invalidateCapacity(date: String, in client: QueryClient) async {
        await client.invalidate(VoucherCapacityKey.self) { $0.date == date }
    }

    private func isBookable(_ train: Train, at now: Date) -> Bool {
        guard isEnabled, let config, config.isActive else { return false }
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

import BetterRailKit
import BetterRailUI
import SwiftUI

/// `voucher-passengers-screen.tsx`, the last step once signed in: how many vouchers to order, within what's left for
/// this phone.
struct VoucherPassengersScreen: View {
    let phone: String

    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @State private var availability = VoucherAvailability()
    @State private var limit: LimitState = .loading
    @State private var selectedPassengers = 1
    @State private var isOrdering = false
    @State private var error: String?
    @State private var booked = 0

    enum LimitState {
        case loading
        case loaded(CapacityLimit)
        case failed(String)
    }

    var body: some View {
        Group {
            if let train = environment.navigationParams.voucherTrain {
                let seats = availability.seats(for: train)
                VoucherPassengersContent(
                    train: train, limit: limit, remaining: seats.remaining, isLow: seats.isLow,
                    selected: $selectedPassengers, isOrdering: isOrdering, error: error,
                    order: { order(train, passengers: $0) }
                )
                .task(id: train.trainNumber) { await loadLimit(train) }
                .task(id: train.trainNumber) { await availability.load(train, environment: environment, honorsFlag: false) }
            }
        }
        .voucherScreen(title: "")
        .haptic(.success, trigger: booked)
    }

    private func loadLimit(_ train: Train) async {
        let date = VoucherHelpers.voucherDate(departure: train.departureTime)
        do {
            limit = .loaded(
                try await VoucherFlow.api(environment).getCapacityLimit(
                    trainNumber: train.trainNumber, departureDate: date))
        } catch VoucherAPIError.cancelled {
        } catch {
            limit = .failed(VoucherFlow.errorText(error))
        }
    }

    private func order(_ train: Train, passengers: Int) {
        // A double tap would order twice, and the extra vouchers can only be cancelled by SMS
        guard !isOrdering else { return }
        error = nil
        isOrdering = true
        let request = router.voucherRequest()
        let departureDate = VoucherHelpers.voucherDate(departure: train.departureTime)
        Task {
            // Only order what can be kept: a lost QR ticket could only be ordered again
            if environment.vouchers.status != .ready { await environment.vouchers.load() }
            guard environment.vouchers.status == .ready else {
                error = Localized.string("voucher.genericError")
                isOrdering = false
                return
            }
            do {
                let code = try await VoucherFlow.api(environment).order(
                    OrderVoucherParams(
                        trainNumber: train.trainNumber, departureDate: departureDate,
                        fromStationId: train.originStationId, toStationId: train.destinationStationId,
                        passengers: passengers))
                // Kept in memory even if the write fails; the ticket offers to save it again
                do {
                    try await environment.vouchers.addOrdered(
                        Voucher(
                            confirmationCode: code, trainNumber: train.trainNumber, departureDate: departureDate,
                            departureTime: train.departureTime, arrivalTime: train.arrivalTime,
                            fromStationId: train.originStationId, toStationId: train.destinationStationId,
                            passengers: passengers, phone: phone, createdAt: .now))
                } catch {
                    environment.telemetry.capture(error, tags: ["feature": "voucher"])
                }
                await VoucherAvailability.invalidateCapacity(date: departureDate, in: environment.queryClient)
                booked += 1
                environment.telemetry.track("voucher_booked", ["passengers": passengers])
                router.complete(request, opening: .voucher(.ticket(code: code)), replacingStep: true)
            } catch {
                self.error = VoucherFlow.errorText(error)
                VoucherFlow.trackFailure("order", error, telemetry: environment.telemetry)
                isOrdering = false
            }
        }
    }
}

struct VoucherPassengersContent: View {
    let train: Train
    let limit: VoucherPassengersScreen.LimitState
    let remaining: Int?
    let isLow: Bool
    @Binding var selected: Int
    let isOrdering: Bool
    let error: String?
    let order: (Int) -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        let max = maxPassengers
        // The cap can drop after a pick (capacity refreshes), so what's shown is also what's ordered
        let passengers = Swift.max(1, min(selected, max ?? 1))
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing[4]) {
                VoucherHero(
                    trainNumber: train.trainNumber, departureTime: train.departureTime, arrivalTime: train.arrivalTime,
                    fromStationId: train.originStationId, toStationId: train.destinationStationId)

                Text(Localized.string("voucher.passengers"))
                    .font(.heebo(24, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(theme.colors.text)
                    .padding(.top, Spacing[2])

                switch limit {
                case .loading:
                    ProgressView().tint(theme.colors.label.color).frame(maxWidth: .infinity)
                case .failed(let message):
                    errorText(message)
                case .loaded:
                    if let max, max == 0 {
                        hint(Localized.string("voucher.noneLeftForPhone"))
                    } else if let max {
                        VStack(spacing: Spacing[3]) {
                            PassengerStepper(value: passengers, max: max) { selected = $0 }
                            hint(Localized.string("voucher.upTo", max))
                            if let remaining {
                                Text(
                                    Localized.string(isLow ? "voucher.almostSoldOut" : "voucher.seatsAvailable", remaining)
                                )
                                .font(.heebo(15, weight: .semibold))
                                .foregroundStyle(isLow ? theme.colors.error : theme.colors.greenText)
                                .multilineTextAlignment(.center)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }

                if let error { errorText(error) }

                if let max, max > 0 {
                    Button { order(passengers) } label: {
                        if isOrdering { ProgressView().tint(theme.colors.whiteText.color) } else {
                            Text(Localized.string("voucher.orderVouchers"))
                        }
                    }
                    .buttonStyle(.themedGlass())
                    .disabled(isOrdering)
                    .accessibilityIdentifier("voucher-order")
                }
            }
            .dynamicTypeSize(...Typography.maxDynamicTypeSize)
            .padding(Spacing[4])
            .padding(.bottom, Spacing[5] - Spacing[4])
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voucher-passengers-screen")
    }

    /// What's left for this phone, within the train's seats; nil until the phone's limit loads
    private var maxPassengers: Int? {
        guard case .loaded(let limit) = limit else { return nil }
        let forPhone = Swift.max(0, limit.maxPassengersPerCustomerPerTrip - limit.currentPassengers)
        return remaining.map { min(forPhone, $0) } ?? forPhone
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.heebo(15))
            .foregroundStyle(theme.colors.label)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    private func errorText(_ text: String) -> some View {
        Text(text)
            .font(.heebo(15, weight: .semibold))
            .foregroundStyle(theme.colors.error)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}

/// `passenger-stepper.ios.tsx`: glass buttons around a rolling count.
private struct PassengerStepper: View {
    let value: Int
    let max: Int
    let onChange: (Int) -> Void

    @State private var countsDown = false
    @State private var haptic = 0

    var body: some View {
        HStack(spacing: 24) {
            stepButton("minus", value - 1, isDisabled: value <= 1)
            Text(verbatim: String(value))
                .font(.heebo(34, weight: .bold))
                .monospacedDigit()
                .frame(minWidth: 40)
                .contentTransition(.numericText(countsDown: countsDown))
                .animation(.spring(response: 0.3, dampingFraction: 0.85), value: value)
            stepButton("plus", value + 1, isDisabled: value >= max)
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
        .haptic(.selection, trigger: haptic)
        // One adjustable element, as RN exposes it
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Localized.string("voucher.passengers"))
        .accessibilityValue(String(value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: change(value + 1)
            case .decrement: change(value - 1)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("voucher-passenger-stepper")
    }

    private func stepButton(_ symbol: String, _ next: Int, isDisabled: Bool) -> some View {
        Button { change(next) } label: {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .frame(width: 38, height: 38)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.circle)
        .disabled(isDisabled)
    }

    private func change(_ next: Int) {
        guard next >= 1, next <= max else { return }
        haptic += 1
        countsDown = next < value
        onChange(next)
    }
}

#if DEBUG
#Preview("Voucher passengers") {
    @Previewable @State var selected = 2
    let limit = try! JSONDecoder().decode(
        CapacityLimit.self,
        from: Data(
            #"{"trainNumber":517,"departureDate":"2026-12-13","currentPassengers":1,"maxPassengersPerCustomerPerTrip":5}"#
                .utf8))
    NavigationStack {
        VoucherPassengersContent(
            train: Train.voucherPreview, limit: .loaded(limit), remaining: 12, isLow: true, selected: $selected,
            isOrdering: false, error: nil, order: { _ in }
        )
        .voucherScreen(title: "")
    }
    .appLanguage(.hebrew)
}
#endif

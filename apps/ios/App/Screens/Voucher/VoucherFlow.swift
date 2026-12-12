import BetterRailKit
import BetterRailUI
import SwiftUI

/// The voucher modal's screens (`app/voucher/_layout.tsx`), under the opaque themed bar with a 17pt title. The modal
/// host adds the close button to the first screen.
struct VoucherRoute: View {
    let step: VoucherStep

    var body: some View {
        switch step {
        case .order: VoucherOrderScreen()
        case .code(let phone): VoucherCodeScreen(phone: phone ?? "")
        case .passengers(let phone): VoucherPassengersScreen(phone: phone ?? "")
        case .ticket(let code): VoucherTicketScreen(code: code ?? "")
        }
    }
}

/// The calls the flow makes to Israel Rail (`voucherApi`). Debug builds launched with `-VoucherFixtures YES` answer
/// them locally, so checking the screens never sends an SMS or places an order.
protocol VoucherService: Sendable {
    func sendCode(phone: String) async throws
    func verifyCode(phone: String, code: String) async throws
    func capacityLimit(trainNumber: Int, departureDate: String) async throws -> CapacityLimit
    func order(_ params: OrderVoucherParams) async throws -> String
}

private struct LiveVoucherService: VoucherService {
    let api: VoucherAPI

    func sendCode(phone: String) async throws { try await api.sendCode(phone: phone) }
    func verifyCode(phone: String, code: String) async throws { try await api.verifyCode(phone: phone, code: code) }
    func capacityLimit(trainNumber: Int, departureDate: String) async throws -> CapacityLimit {
        try await api.getCapacityLimit(trainNumber: trainNumber, departureDate: departureDate)
    }
    func order(_ params: OrderVoucherParams) async throws -> String { try await api.order(params) }
}

@MainActor
enum VoucherFlow {
    static func service(_ environment: AppEnvironment) -> any VoucherService {
        #if DEBUG
        if VoucherFixtures.isOn { return VoucherFixtures.Service() }
        #endif
        return LiveVoucherService(api: VoucherAPI(language: environment.settings.language))
    }

    /// The train the order is for (`voucherTrain`); debug fixtures fill in one when nothing opened the flow with it
    static func train(_ environment: AppEnvironment) -> Train? {
        #if DEBUG
        if VoucherFixtures.isOn, environment.navigationParams.voucherTrain == nil { return VoucherFixtures.train }
        #endif
        return environment.navigationParams.voucherTrain
    }

    /// `voucherErrorText`
    static func errorText(_ error: any Error) -> String {
        let failure = VoucherFailure(error)
        if case .message(let message) = failure { return message }
        return Localized.string(failure.localizationKey ?? "voucher.genericError")
    }

    /// `trackVoucherFailure`. RN also links the Sentry replay; the native app records none.
    static func trackFailure(_ step: String, _ error: any Error, telemetry: Telemetry) {
        telemetry.track("voucher_failed", ["step": step, "reason": VoucherFailure.reason(for: error)])
    }
}

extension Router {
    /// The voucher modal, which every step of the flow sits in
    fileprivate var voucherModal: PresentedModal? { modals.last { $0.root.flow == .voucher } }

    /// `router.back()` inside the voucher modal
    func popVoucherStep() {
        guard let modal = voucherModal, !modal.path.isEmpty else { return }
        setModalPath(modal.id, Array(modal.path.dropLast()))
    }

    /// Binds a request to the voucher step on top now, for `complete(_:opening:replacingStep:)`
    func voucherRequest() -> FlowStepRequest? {
        FlowStepRequest(flow: .voucher, modals: modalStacks)
    }

    /// Pushes the request's next step, or replaces the step with it (`router.replace`), unless the rider left the step
    /// that sent it or closed its modal meanwhile
    func complete(_ request: FlowStepRequest?, opening next: Route, replacingStep: Bool = false) {
        guard let request, let path = request.path(opening: next, replacingStep: replacingStep, in: modalStacks) else {
            return
        }
        setModalPath(request.modalId, path)
    }

    private var modalStacks: [ModalStack] { modals.map { ModalStack(id: $0.id, root: $0.root, path: $0.path) } }

    /// `closeVoucherFlow`: closes the whole modal, not only the step on top
    func closeVoucherFlow() {
        if let modal = voucherModal { dismiss(modal.id) }
    }

    /// Whether `route` opened the voucher modal rather than being pushed in it
    func isVoucherRoot(_ route: Route) -> Bool {
        voucherModal.map { $0.path.isEmpty && $0.root == route } ?? true
    }
}

extension View {
    /// The voucher stack's screen chrome: the opaque bar with a 17pt title, on the theme's background
    func voucherScreen(title: String) -> some View {
        modifier(VoucherScreenChrome(title: title))
    }
}

private struct VoucherScreenChrome: ViewModifier {
    let title: String
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(theme.colors.background)
            .legacyOpaqueNavigationBar(title: title, titleSize: 17)
    }
}

#if DEBUG
/// `-VoucherFixtures YES`: local answers for every voucher call and a train to order for, so the flow can be checked
/// on the simulator without an SMS or an order. The code `00000` fails as a wrong code.
enum VoucherFixtures {
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "VoucherFixtures") }

    /// Tomorrow's 08:12 from Tel Aviv Savidor to Jerusalem Yitzhak Navon
    static var train: Train {
        let calendar = IsraelTime.calendar
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: .now) ?? .now
        let departure = calendar.date(bySettingHour: 8, minute: 12, second: 0, of: tomorrow) ?? .now
        return Train(
            trainNumber: 517, originStationId: 3700, destinationStationId: 680, departureTime: departure,
            departureTimeString: "", arrivalTime: departure.addingTimeInterval(38 * 60), arrivalTimeString: "",
            originPlatform: 3, destinationPlatform: 1)
    }

    struct Service: VoucherService {
        func sendCode(phone: String) async throws { try await Task.sleep(for: .milliseconds(600)) }

        func verifyCode(phone: String, code: String) async throws {
            try await Task.sleep(for: .milliseconds(600))
            if code == "00000" { throw VoucherAPIError.rejected(serverMessage: "INVALID_OTP") }
        }

        func capacityLimit(trainNumber: Int, departureDate: String) async throws -> CapacityLimit {
            try await Task.sleep(for: .milliseconds(600))
            let json = """
                {"trainNumber":\(trainNumber),"departureDate":"\(departureDate)","currentPassengers":1,\
                "maxPassengersPerCustomerPerTrip":5}
                """
            return try JSONDecoder().decode(CapacityLimit.self, from: Data(json.utf8))
        }

        func order(_ params: OrderVoucherParams) async throws -> String {
            try await Task.sleep(for: .milliseconds(800))
            return "202612130517"
        }
    }
}
#endif

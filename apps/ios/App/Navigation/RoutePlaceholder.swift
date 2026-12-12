import BetterRailKit
import BetterRailUI
import SwiftUI

// TODO(phase 4): the real screens replace these.

/// Any other route: its path and params, and the screens its flow pushes.
struct RoutePlaceholder: View {
    let route: Route
    @Environment(Router.self) private var router

    var body: some View {
        switch route {
        case .routeList(let params): RouteListScreen(params: params)
        case .selectStation(let params): SelectStationScreen(params: params)
        case .filter: FilterSheet()
        case .fares(let originId, let destinationId): FaresSheet(originId: originId, destinationId: destinationId)
        case .trainInfoPrompt: TrainInfoPromptSheet()
        case .routeDetails: RouteDetailsScreen(kind: .routeDetails)
        case .activeRide: ActiveRideScreen()
        case .trainInfo: TrainInfoScreen()
        case .settings(let page): SettingsRoute(page: page)
        case .recurringRide(let params): RecurringRideScreen(params: params)
        case .voucher(let step): VoucherRoute(step: step)
        case .widgetOnboarding(let step): WidgetOnboardingScreen(step: step)
        default: placeholder
        }
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(route.path)
                .font(.title2.monospaced().bold())
                .accessibilityIdentifier("route.\(route.path)")
            Text(String(describing: route))
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            ForEach(route.next, id: \.self) { next in
                Button(next.path) { router.open(next) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: route.presentation == .formSheet ? nil : .infinity, alignment: .topLeading)
        .padding()
    }
}

extension Route {
    /// The screens this one leads to inside its flow
    fileprivate var next: [Route] {
        switch self {
        case .announcements: [.urgentAnnouncements]
        case .voucher(.order): [.voucher(.code(phone: nil))]
        case .voucher(.code(let phone)): [.voucher(.passengers(phone: phone))]
        case .voucher(.passengers): [.voucher(.ticket(code: nil))]
        case .liveAnnouncement(nil): AppScreen.LiveAnnouncement.allCases.map { .liveAnnouncement($0) }
        case .widgetOnboarding(let step): (step ?? 0) < 3 ? [.widgetOnboarding(step: (step ?? 0) + 1)] : []
        case .activeRide: [.trainInfo]
        default: []
        }
    }
}

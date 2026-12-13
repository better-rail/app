import BetterRailKit
import SwiftUI

/// The screen a route shows, pushed on a stack or presented as a modal.
struct RouteDestination: View {
    let route: Route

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
        case .serviceStatus: ServiceStatusScreen()
        case .serviceStatusLine(let lineId): LineScreen(lineId: lineId)
        case .station(let stationId): StationScreen(stationId: stationId)
        case .delayGuard: DelayGuardScreen(variant: .sheet)
        case .notificationsStation(let stationId): StationAlertEditScreen(stationId: stationId)
        case .notificationsTrain: DelayGuardScreen(variant: .page)
        }
    }
}

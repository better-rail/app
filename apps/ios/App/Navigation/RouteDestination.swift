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
        case .buses(let stationId, let time, let line): BusesSheet(stationId: stationId, time: time, openLine: line)
        case .settings(let page): SettingsRoute(page: page)
        case .recurringRide(let params): RecurringRideScreen(params: params)
        case .voucher(let step): VoucherRoute(step: step)
        case .widgetOnboarding(let step): WidgetOnboardingScreen(step: step)
        case .serviceStatus: ServiceStatusScreen()
        case .serviceLine(let lineId): LineScreen(lineId: lineId)
        case .serviceLineTrain(let lineId, let trainNumber): LineTrainScreen(lineId: lineId, trainNumber: trainNumber)
        case .serviceUpdate(let id): ServiceUpdateScreen(updateId: id)
        case .serviceStation(let stationId), .station(let stationId): StationScreen(stationId: stationId)
        case .routeStations(let originId, let destinationId):
            RouteStationsScreen(originId: originId, destinationId: destinationId)
        case .stationAlertSettings(let stationId): NotificationsSetupScreen(initialStationId: stationId)
        }
    }
}

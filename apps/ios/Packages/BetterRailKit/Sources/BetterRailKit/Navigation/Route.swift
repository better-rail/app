import Foundation

/// A screen of the app: every ported expo-router route in `apps/mobile/app`, with the params it reads. The `(main)`
/// stack's screens come first, then the root stack's modals.
public enum Route: Hashable, Codable, Sendable {
    // (main)
    case routeList(RouteListParams)
    /// Reads its route from in-memory state, as RN's navigation params store
    case routeDetails
    case selectStation(SelectStationParams)
    case filter
    case fares(originId: String?, destinationId: String?)
    case trainInfoPrompt
    case recurringRide(RecurringRideParams)
    /// A station's card (`station.tsx`): its status, next trains, entrances and hours. Over the main stack from route
    /// details, or over the Service Status modal (`service-status/station.tsx`).
    case station(stationId: String)
    /// Delay Notifications for a train (`delay-guard.tsx`); reads its train from in-memory state, as RN's navigation
    /// params store
    case delayGuard

    // Root stack
    /// nil is the settings list
    case settings(AppScreen.Settings?)
    case activeRide
    case trainInfo
    case voucher(VoucherStep)
    /// nil is the announcement, then steps 1 to 3
    case widgetOnboarding(step: Int?)
    /// The Service Status modal's list of lines (`service-status/index.tsx`)
    case serviceStatus
    /// A line's details, pushed in the Service Status modal (`service-status/line.tsx`)
    case serviceStatusLine(lineId: String)
    /// A followed station's lines and days, pushed in settings (`settings/notifications-station.tsx`)
    case notificationsStation(stationId: String)
    /// A watched train's Delay Notifications, pushed in settings (`settings/notifications-train.tsx`)
    case notificationsTrain
}

/// The route list's params (`route-list.tsx`). `deepLink` marks a list a link opened, which the next link replaces.
public struct RouteListParams: Hashable, Codable, Sendable {
    public var originId: String
    public var destinationId: String
    public var time: Date
    public var enableQuery: Bool
    public var trip: String?
    public var viaStationId: String?
    public var deepLink: Bool

    public init(
        originId: String, destinationId: String, time: Date, enableQuery: Bool = true, trip: String? = nil,
        viaStationId: String? = nil, deepLink: Bool = false
    ) {
        self.originId = originId
        self.destinationId = destinationId
        self.time = time
        self.enableQuery = enableQuery
        self.trip = trip
        self.viaStationId = viaStationId
        self.deepLink = deepLink
    }
}

/// `select-station.tsx`'s params, raw as `useLocalSearchParams` gives them.
public struct SelectStationParams: Hashable, Codable, Sendable {
    public var selectionType: String?
    public var stationIds: String?
    public var currentStationId: String?
    public var trainStartId: String?
    public var samePlatformIds: String?
    public var acrossPlatformIds: String?

    public init(
        selectionType: String? = nil, stationIds: String? = nil, currentStationId: String? = nil,
        trainStartId: String? = nil, samePlatformIds: String? = nil, acrossPlatformIds: String? = nil
    ) {
        self.selectionType = selectionType
        self.stationIds = stationIds
        self.currentStationId = currentStationId
        self.trainStartId = trainStartId
        self.samePlatformIds = samePlatformIds
        self.acrossPlatformIds = acrossPlatformIds
    }
}

/// `recurring-ride.tsx`'s params: a saved ride's id, or the stations and departure of a new one.
public struct RecurringRideParams: Hashable, Codable, Sendable {
    public var rideId: String?
    public var originId: String?
    public var destinationId: String?
    public var viaStationId: String?
    public var departureAt: String?

    public init(
        rideId: String? = nil, originId: String? = nil, destinationId: String? = nil, viaStationId: String? = nil,
        departureAt: String? = nil
    ) {
        self.rideId = rideId
        self.originId = originId
        self.destinationId = destinationId
        self.viaStationId = viaStationId
        self.departureAt = departureAt
    }
}

/// The voucher flow's screens (`app/voucher`)
public enum VoucherStep: Hashable, Codable, Sendable {
    case order
    case code(phone: String?)
    case passengers(phone: String?)
    case ticket(code: String?)
}

extension AppScreen.Settings: Codable {}

/// How a route shows, from the presentation its `_layout.tsx` gives it.
public enum RoutePresentation: Hashable, Sendable {
    /// Pushed on the main stack, or inside its modal flow
    case push
    /// `presentation: "modal"`: a page sheet
    case sheet
    /// `formSheetOptions`: a sheet sized to its content, with a grabber
    case formSheet
    /// `presentation: "fullScreenModal"`
    case fullScreenCover
    /// `stationSheetOptions`: a long page, so the sheet opens to most of the screen and grows to all of it
    case stationSheet
}

/// A modal with its own stack (a nested `_layout.tsx`): its screens push inside it.
public enum ModalFlow: Hashable, Sendable {
    case settings, voucher, widgetOnboarding, serviceStatus
}

extension Route {
    public var presentation: RoutePresentation {
        switch self {
        case .routeList, .routeDetails: .push
        case .selectStation: .fullScreenCover
        case .filter, .fares, .trainInfoPrompt, .recurringRide, .trainInfo, .delayGuard: .formSheet
        case .settings, .activeRide, .voucher, .serviceStatus, .serviceStatusLine, .notificationsStation,
            .notificationsTrain:
            .sheet
        case .widgetOnboarding: .fullScreenCover
        case .station: .stationSheet
        }
    }

    public var flow: ModalFlow? {
        switch self {
        case .settings, .notificationsStation, .notificationsTrain: .settings
        case .voucher: .voucher
        case .widgetOnboarding: .widgetOnboarding
        case .serviceStatus, .serviceStatusLine: .serviceStatus
        default: nil
        }
    }

    /// The screen a flow's page opens over when nothing of the flow is showing: a link straight to a line still gets
    /// the list of lines beneath it to go back to (`unstable_settings.initialRouteName`)
    public var flowRoot: Route? {
        switch self {
        case .serviceStatusLine: .serviceStatus
        default: nil
        }
    }

    /// The expo-router path ("settings/tip-jar")
    public var path: String {
        switch self {
        case .routeList: "route-list"
        case .routeDetails: "route-details"
        case .selectStation: "select-station"
        case .filter: "filter"
        case .fares: "fares"
        case .trainInfoPrompt: "train-info-prompt"
        case .recurringRide: "recurring-ride"
        case .settings(let page): page.map { "settings/\($0.rawValue)" } ?? "settings"
        case .activeRide: "active-ride"
        case .trainInfo: "train-info"
        case .voucher(.order): "voucher"
        case .voucher(.code): "voucher/code"
        case .voucher(.passengers): "voucher/passengers"
        case .voucher(.ticket): "voucher/ticket"
        case .widgetOnboarding(let step): step.map { "widget-onboarding/step-\($0)" } ?? "widget-onboarding"
        case .station: "station"
        case .delayGuard: "delay-guard"
        case .serviceStatus: "service-status"
        case .serviceStatusLine: "service-status/line"
        case .notificationsStation: "settings/notifications-station"
        case .notificationsTrain: "settings/notifications-train"
        }
    }

    /// The route an expo-router link opens
    public init(_ screen: AppScreen) {
        switch screen {
        case .filter: self = .filter
        case .recurringRide(let rideId, let originId, let destinationId, let viaStationId, let departureAt):
            self = .recurringRide(
                RecurringRideParams(
                    rideId: rideId, originId: originId, destinationId: destinationId, viaStationId: viaStationId,
                    departureAt: departureAt))
        case .routeDetails: self = .routeDetails
        case .selectStation(let type, let ids, let current, let trainStart, let samePlatform, let acrossPlatform):
            self = .selectStation(
                SelectStationParams(
                    selectionType: type, stationIds: ids, currentStationId: current, trainStartId: trainStart,
                    samePlatformIds: samePlatform, acrossPlatformIds: acrossPlatform))
        case .trainInfoPrompt: self = .trainInfoPrompt
        case .activeRide: self = .activeRide
        case .settings(let page): self = .settings(page)
        case .trainInfo: self = .trainInfo
        case .voucherOrder: self = .voucher(.order)
        case .voucherCode(let phone): self = .voucher(.code(phone: phone))
        case .voucherPassengers(let phone): self = .voucher(.passengers(phone: phone))
        case .voucherTicket(let code): self = .voucher(.ticket(code: code))
        case .widgetOnboarding(let step): self = .widgetOnboarding(step: step)
        case .serviceStatus: self = .serviceStatus
        case .serviceStatusLine(let lineId): self = .serviceStatusLine(lineId: lineId)
        case .station(let stationId), .serviceStatusStation(let stationId): self = .station(stationId: stationId)
        case .notificationsStation(let stationId): self = .notificationsStation(stationId: stationId)
        }
    }
}

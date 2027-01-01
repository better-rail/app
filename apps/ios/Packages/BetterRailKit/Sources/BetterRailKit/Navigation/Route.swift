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

    // Root stack
    /// nil is the settings list
    case settings(AppScreen.Settings?)
    case activeRide
    case trainInfo
    /// The buses leaving a station's stops around `time` (a train's arrival there), `line` opened. Native only.
    case buses(stationId: Int, time: Date, line: String? = nil)
    case voucher(VoucherStep)
    /// nil is the announcement, then steps 1 to 3
    case widgetOnboarding(step: Int?)
    /// `app/service-status`: how every line is running
    case serviceStatus
    /// A line's page, pushed inside the service status modal
    case serviceLine(lineId: String)
    /// A train with a route change on a line, pushed from the line's page
    case serviceLineTrain(lineId: String, trainNumber: Int)
    /// A change Israel Railways announced, pushed from the list of them or from a station's card. Native only.
    case serviceUpdate(id: String)
    /// A station's card, over the service status modal
    case serviceStation(stationId: String)
    /// `(main)/station`: the same card over whatever is open, with no list of lines beneath it
    case station(stationId: String)
    /// The same card for a route's two stations, with a switch between them: the first page over the service status's map in
    /// place of the list of lines. Native only.
    case routeStations(originId: String, destinationId: String)
    /// `settings/notifications-station`: one followed station's alerts
    case stationAlertSettings(stationId: String)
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
    /// `stationSheetOptions`: a sheet at 70% of the screen that grows to all of it, like an Apple Maps place card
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
        case .filter, .fares, .trainInfoPrompt, .recurringRide, .trainInfo: .formSheet
        case .settings, .activeRide, .voucher, .buses, .serviceStatus, .serviceLine, .serviceLineTrain, .serviceUpdate,
            .routeStations, .stationAlertSettings:
            .sheet
        case .widgetOnboarding: .fullScreenCover
        case .serviceStation, .station: .stationSheet
        }
    }

    public var flow: ModalFlow? {
        switch self {
        case .settings(.notifications), .settings(.notificationsStations), .stationAlertSettings: .serviceStatus
        case .settings: .settings
        case .voucher: .voucher
        case .widgetOnboarding: .widgetOnboarding
        case .serviceStatus, .serviceLine, .serviceLineTrain, .serviceUpdate, .routeStations: .serviceStatus
        default: nil
        }
    }

    /// A page the service status's map opens with, which the others of its flow are pushed over
    public var isStatusRoot: Bool {
        switch self {
        case .serviceStatus, .routeStations: true
        default: false
        }
    }

    /// Whether this route can push inside the currently presented modal's flow. Station notifications can be entered
    /// from both Service Status and Settings, so it stays inside whichever modal the rider opened it from.
    public func pushesIn(_ activeFlow: ModalFlow?) -> Bool {
        guard let activeFlow else { return false }
        if case .settings(.notifications) = self {
            return activeFlow == .serviceStatus || activeFlow == .settings
        }
        return flow == activeFlow
    }

    /// The screen a link straight to this one still gets beneath it (`unstable_settings.initialRouteName` in
    /// `app/service-status/_layout.tsx`): the list of lines under a line's page, a station's card, or the station
    /// alerts pages, which the list's bar opens.
    public var initialRoute: Route? {
        switch self {
        case .serviceLine, .serviceLineTrain, .serviceUpdate, .serviceStation, .settings(.notifications),
            .settings(.notificationsStations), .stationAlertSettings:
            .serviceStatus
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
        case .buses: "buses"
        case .voucher(.order): "voucher"
        case .voucher(.code): "voucher/code"
        case .voucher(.passengers): "voucher/passengers"
        case .voucher(.ticket): "voucher/ticket"
        case .widgetOnboarding(let step): step.map { "widget-onboarding/step-\($0)" } ?? "widget-onboarding"
        case .serviceStatus: "service-status"
        case .serviceLine: "service-status/line"
        case .serviceLineTrain: "service-status/train"
        case .serviceUpdate: "service-status/update"
        case .serviceStation: "service-status/station"
        case .station: "station"
        case .routeStations: "route-stations"
        case .stationAlertSettings: "settings/notifications-station"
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
        // `line-screen.tsx` redirects to the list without a line it knows
        case .serviceLine(let lineId):
            self = lineId.flatMap { RailLines.lineInForce($0) }.map { .serviceLine(lineId: $0.id) } ?? .serviceStatus
        case .serviceLineTrain(let lineId, let trainNumber):
            if let line = lineId.flatMap({ RailLines.lineInForce($0) }), let trainNumber {
                self = .serviceLineTrain(lineId: line.id, trainNumber: trainNumber)
            } else {
                self = .serviceStatus
            }
        case .serviceStation(let stationId): self = stationId.map { .serviceStation(stationId: $0) } ?? .serviceStatus
        case .station(let stationId): self = .station(stationId: stationId)
        case .stationAlertSettings(let stationId):
            self = stationId.map { .stationAlertSettings(stationId: $0) } ?? .settings(.notifications)
        }
    }
}

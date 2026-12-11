import Foundation

/// A screen of the app: every expo-router route in `apps/mobile/app`, with the params it reads. The `(main)` stack's
/// screens come first, then the root stack's modals.
public enum Route: Hashable, Codable, Sendable {
    // (main)
    case routeList(RouteListParams)
    /// Reads its route from in-memory state, as RN's navigation params store
    case routeDetails
    case selectStation(SelectStationParams)
    case stationHours(stationId: String?)
    case filter
    case fares(originId: String?, destinationId: String?)
    case trainInfoPrompt
    case livePermissions
    case recurringRide(RecurringRideParams)

    // Root stack
    /// nil is the settings list
    case settings(AppScreen.Settings?)
    case activeRide
    case trainInfo
    case announcements
    case urgentAnnouncements
    case voucher(VoucherStep)
    /// nil is the announcement's first page
    case liveAnnouncement(AppScreen.LiveAnnouncement?)
    /// nil is the announcement, then steps 1 to 3
    case widgetOnboarding(step: Int?)
    case paywall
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
extension AppScreen.LiveAnnouncement: Codable {}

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
}

/// A modal with its own stack (a nested `_layout.tsx`): its screens push inside it.
public enum ModalFlow: Hashable, Sendable {
    case settings, voucher, announcements, liveAnnouncement, widgetOnboarding
}

extension Route {
    public var presentation: RoutePresentation {
        switch self {
        case .routeList, .routeDetails: .push
        case .selectStation: .fullScreenCover
        case .stationHours, .filter, .fares, .trainInfoPrompt, .livePermissions, .recurringRide, .trainInfo: .formSheet
        case .settings, .activeRide, .announcements, .urgentAnnouncements, .voucher: .sheet
        case .liveAnnouncement, .widgetOnboarding, .paywall: .fullScreenCover
        }
    }

    public var flow: ModalFlow? {
        switch self {
        case .settings: .settings
        case .voucher: .voucher
        case .announcements, .urgentAnnouncements: .announcements
        case .liveAnnouncement: .liveAnnouncement
        case .widgetOnboarding: .widgetOnboarding
        default: nil
        }
    }

    /// The expo-router path ("settings/tip-jar")
    public var path: String {
        switch self {
        case .routeList: "route-list"
        case .routeDetails: "route-details"
        case .selectStation: "select-station"
        case .stationHours: "station-hours"
        case .filter: "filter"
        case .fares: "fares"
        case .trainInfoPrompt: "train-info-prompt"
        case .livePermissions: "live-permissions"
        case .recurringRide: "recurring-ride"
        case .settings(let page): page.map { "settings/\($0.rawValue)" } ?? "settings"
        case .activeRide: "active-ride"
        case .trainInfo: "train-info"
        case .announcements: "announcements"
        case .urgentAnnouncements: "announcements/urgent"
        case .voucher(.order): "voucher"
        case .voucher(.code): "voucher/code"
        case .voucher(.passengers): "voucher/passengers"
        case .voucher(.ticket): "voucher/ticket"
        case .liveAnnouncement(let page): page.map { "live-announcement/\($0.rawValue)" } ?? "live-announcement"
        case .widgetOnboarding(let step): step.map { "widget-onboarding/step-\($0)" } ?? "widget-onboarding"
        case .paywall: "paywall"
        }
    }

    /// The route an expo-router link opens
    public init(_ screen: AppScreen) {
        switch screen {
        case .filter: self = .filter
        case .livePermissions: self = .livePermissions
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
        case .stationHours(let stationId): self = .stationHours(stationId: stationId)
        case .trainInfoPrompt: self = .trainInfoPrompt
        case .activeRide: self = .activeRide
        case .announcements: self = .announcements
        case .urgentAnnouncements: self = .urgentAnnouncements
        case .liveAnnouncement(let page): self = .liveAnnouncement(page)
        case .paywall: self = .paywall
        case .settings(let page): self = .settings(page)
        case .trainInfo: self = .trainInfo
        case .voucherOrder: self = .voucher(.order)
        case .voucherCode(let phone): self = .voucher(.code(phone: phone))
        case .voucherPassengers(let phone): self = .voucher(.passengers(phone: phone))
        case .voucherTicket(let code): self = .voucher(.ticket(code: code))
        case .widgetOnboarding(let step): self = .widgetOnboarding(step: step)
        }
    }
}

import Foundation

/// Everything a station's card shows about how the station is doing right now: its headline, its lines, the
/// disruptions that name it, and whether it is open. The same composition as RN's `useStationCardStatus`
/// (`use-station-card-status.ts`), over what the screen fetched.
public struct StationCardStatus: Sendable, Hashable {
    public var dayType: DayType
    /// The lines calling there with each one's status, the headline level and the disruptions naming the station
    public var status: StationStatus
    /// How the card colours the headline; nil while it waits on the station's next trains
    public var kind: StationStatusKind?
    /// Israel's clock at `now`, for the entrances' badges (`OpenState.badge(at:)`)
    public var clock: WallClock
    /// Whether the station is open, from its entrances' hours; nil while its page loads, `.unknown` when the page
    /// can't be had or lists no entrance hours
    public var openState: OpenState?

    /// - Parameters:
    ///   - snapshot: the network's status, nil while there is none
    ///   - dayType: the timetable to show the station on; nil picks today's, or the first a line calls there on
    ///     (`DayType.forStation`)
    ///   - departures: the station's next trains (`ServiceStatusAPI.getNextTrains`)
    ///   - info: the station's page (`ServiceStatusAPI.getStationInfo`)
    ///   - now: the instant; the status reads it on Israel's clock, wherever the phone is
    public init(
        snapshot: ServiceStatusSnapshot?, stationId: String, dayType: DayType? = nil,
        departures: Fetched<StationDepartures>, info: Fetched<StationInfo>, now: Date
    ) {
        let dayType = dayType ?? .forStation(stationId, at: now)
        let status = StationStatus(
            snapshot: snapshot, stationId: stationId, dayType: dayType, departures: departures, now: now)
        let clock = WallClock(now)
        self.dayType = dayType
        self.status = status
        self.clock = clock
        kind = status.kind(stationClosed: info.value?.closed != nil)
        switch info {
        case .loading: openState = nil
        case .unavailable: openState = .unknown
        case .loaded(let info): openState = info.entrances.openState(at: clock)
        }
    }
}

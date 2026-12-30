import Foundation

/// What Israel Railways tells of a station: the announced changes it is in, in our words, and the notices of its page
/// that none of them was read from.
public struct StationUpdates: Sendable, Hashable {
    public let updates: [ServiceUpdate]
    public let notices: [StationNotice]

    public init(_ stationId: String, updates: [ServiceUpdate]?, notices: [StationNotice] = []) {
        let noticeIds = Set(notices.map(\.id))
        // By its notices too: the page has them for the stations Israel Railways itself put them on
        let here = (updates ?? []).filter {
            $0.stationIds?.contains(stationId) == true || !noticeIds.isDisjoint(with: $0.noticeIds ?? [])
        }
        let told = Set(here.flatMap { $0.noticeIds ?? [] })
        self.updates = here
        self.notices = notices.filter { !told.contains($0.id) }
    }
}

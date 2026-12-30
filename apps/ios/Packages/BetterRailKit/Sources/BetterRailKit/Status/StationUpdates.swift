import Foundation

/// What Israel Railways tells of a station: the announced changes it is in, in our words, and the notices of its page
/// that none of them was read from.
public struct StationUpdates: Sendable, Hashable {
    public let updates: [ServiceUpdate]
    public let notices: [StationNotice]

    public init(_ stationId: String, updates: [ServiceUpdate]?, notices: [StationNotice] = []) {
        let updates = updates ?? []
        let named = updates.filter { $0.stationIds?.contains(stationId) == true }
        // By its notices too: the page has them for the stations Israel Railways itself put them on. Of several changes
        // out of one notice, those that name other stations are not for this one.
        let noticeIds = Set(notices.map(\.id))
        let split = Set(named.flatMap { $0.noticeIds ?? [] })
        let here = updates.filter { update in
            named.contains { $0.id == update.id }
                || (update.noticeIds ?? []).contains {
                    noticeIds.contains($0) && (update.stationIds?.isEmpty != false || !split.contains($0))
                }
        }
        let told = Set(here.flatMap { $0.noticeIds ?? [] })
        self.updates = here
        self.notices = notices.filter { !told.contains($0.id) }
    }
}

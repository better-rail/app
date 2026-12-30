import Foundation

/// The time the planner searches at: one the rider picked, or "now", which moves with the clock (Android's
/// `PlannerViewModel`, where no picked date means now).
public struct PlannerTime: Sendable, Equatable {
    /// The picked time; nil for "now"
    public private(set) var picked: Date?
    /// "Now" as the search run ahead of time had it. Find Routes searches with it while it is recent, so the list
    /// finds that search's trains and opens with them.
    public private(set) var anchor: Date

    /// Closer than this, or past, a picked time is "now": the planner's label calls it that
    /// (`RelativeDateFormat.plannerLabel`)
    static let pickedReach: TimeInterval = 2 * 60
    /// How old "now" gets while the planner is open before it moves on, and searches again
    public static let openAge: TimeInterval = 2 * 60
    /// How old it may be for Find Routes to still search with it: more than an open planner lets it get
    public static let searchAge: TimeInterval = 5 * 60

    public init(now: Date) { anchor = now }

    /// What a search now would be for
    public var date: Date { picked ?? anchor }

    /// Searching at "now", which moves on, rather than at a time the rider picked
    public var isNow: Bool { picked == nil }

    public mutating func pick(_ date: Date, now: Date) {
        picked = date.timeIntervalSince(now) >= Self.pickedReach ? date : nil
        if picked == nil { anchor = now }
    }

    /// Lets go of a picked time that has come, and moves "now" on once it is `maxAge` old, or at once when the clock
    /// was set back past it
    public mutating func refresh(now: Date, maxAge: TimeInterval) {
        if let picked {
            if picked.timeIntervalSince(now) < Self.pickedReach { pick(now, now: now) }
            return
        }
        let age = now.timeIntervalSince(anchor)
        if age < 0 || age >= maxAge { anchor = now }
    }
}

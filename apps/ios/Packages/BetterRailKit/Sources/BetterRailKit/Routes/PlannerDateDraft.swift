import Foundation

/// The planner wheel's local selection, as in RN's date-picker-draft.ts.
public struct PlannerDateDraft: Sendable {
    public var selection: Date
    private var committed: Date

    public init(_ date: Date) {
        selection = date
        committed = date
    }

    /// The checkmark and sheet dismissal can both fire. Only a new selection should trigger a search.
    public mutating func commit(now: Date) -> Date? {
        guard selection != committed else { return nil }
        committed = selection
        return max(selection, now)
    }
}

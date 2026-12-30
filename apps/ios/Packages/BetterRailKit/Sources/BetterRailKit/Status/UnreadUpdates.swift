/// Which announced changes are new to the rider: those the list of them hasn't shown yet
public enum UnreadUpdates {
    /// As many ids as are remembered: far more than are ever announced at once
    public static let limit = 200

    public static func hasUnread(_ ids: [String], seen: [String]) -> Bool {
        ids.contains { !seen.contains($0) }
    }

    /// `seen` once the list has shown `ids`, which go last: the oldest are forgotten first, never one that is on the
    /// list. The ones no longer announced stay, so a change that is gone from one reading and back in the next isn't
    /// new again.
    public static func seen(_ seen: [String], showing ids: [String]) -> [String] {
        Array((seen.filter { !ids.contains($0) } + ids).suffix(limit))
    }
}

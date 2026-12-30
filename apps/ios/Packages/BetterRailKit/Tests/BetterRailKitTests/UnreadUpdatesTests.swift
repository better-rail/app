import Testing

@testable import BetterRailKit

/// Which announced changes are new to the rider
struct UnreadUpdatesTests {
    @Test func aChangeIsNewUntilTheListHasShownIt() {
        #expect(UnreadUpdates.hasUnread(["works"], seen: []))
        let seen = UnreadUpdates.seen([], showing: ["works", "entrance"])
        #expect(!UnreadUpdates.hasUnread(["works", "entrance"], seen: seen))
        #expect(UnreadUpdates.hasUnread(["works", "entrance", "fault"], seen: seen))
        #expect(!UnreadUpdates.hasUnread([], seen: []))
    }

    @Test func aChangeGoneAndBackIsntNewAgain() {
        var seen = UnreadUpdates.seen([], showing: ["works", "entrance"])
        seen = UnreadUpdates.seen(seen, showing: ["entrance"])
        #expect(seen == ["works", "entrance"])
        #expect(!UnreadUpdates.hasUnread(["works"], seen: seen))
    }

    @Test func onlyTheLatestAreRemembered() {
        let old = (0..<UnreadUpdates.limit).map { "old-\($0)" }
        let seen = UnreadUpdates.seen(old, showing: ["new"])
        #expect(seen.count == UnreadUpdates.limit)
        #expect(seen.last == "new")
        #expect(seen.first == "old-1")
    }

    @Test func oneOnTheListIsNeverTheOneForgotten() {
        let old = (0..<UnreadUpdates.limit).map { "old-\($0)" }
        let seen = UnreadUpdates.seen(old, showing: ["old-0", "new"])
        #expect(!UnreadUpdates.hasUnread(["old-0", "new"], seen: seen))
        #expect(seen.suffix(2) == ["old-0", "new"])
        #expect(seen.first == "old-2")
    }
}

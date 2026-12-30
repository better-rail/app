/// How high the service status sheet was on the pages from which one opened that is on the map too: a station's card, or
/// an announced change. Drawn up, the sheet would hide the map that goes there, so it comes down as such a page opens,
/// and goes back up on the page it was opened from, however many were opened from it meanwhile.
public struct StatusSheetHeights<Page: Equatable, Height: Equatable> {
    /// What is open: the pages of the sheet, and whether a station's card is over them
    public struct Place: Equatable {
        public let path: [Page]
        public let hasStation: Bool

        public init(path: [Page], hasStation: Bool) {
            self.path = path
            self.hasStation = hasStation
        }

        fileprivate func isOpened(from origin: [Page]) -> Bool {
            path.starts(with: origin) && (path.count > origin.count || hasStation)
        }
    }

    private var before: [(path: [Page], height: Height)] = []

    public init() {}

    /// The height the sheet goes to, if it has to, now that the rider went from one place to another. `isOnMap`: the page
    /// on top is one the map goes to.
    public mutating func move(from old: Place, to new: Place, isOnMap: Bool, height: Height, lowered: Height) -> Height? {
        let left = before.filter { !new.isOpened(from: $0.path) }
        before.removeAll { !new.isOpened(from: $0.path) }
        // Not when it is come back to: the sheet is then as the rider has it
        let opens = new.hasStation ? !old.hasStation : isOnMap && new.path != old.path && new.path.count >= old.path.count
        if opens {
            guard height != lowered else { return nil }
            before.append((new.hasStation ? new.path : old.path, height))
            return lowered
        }
        return new.hasStation ? nil : left.first { $0.path == new.path }?.height
    }

    /// The map is in use, and the sheet doesn't go back up over it
    public mutating func forget() { before = [] }
}

/// How high the service status sheet was on the pages from which one opened that is on the map too: a station's card, or
/// an announced change. Drawn up, the sheet would hide the map that goes there, so it comes down as such a page opens,
/// and goes back up on the page it was opened from, however many were opened from it meanwhile. Any other page leaves the
/// sheet as the rider has it.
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
        guard new.hasStation else {
            // Not when it is come back to: the sheet is then as the rider has it
            guard isOnMap, new.path != old.path, new.path.count >= old.path.count else {
                return left.first { $0.path == new.path }?.height
            }
            guard height != lowered else { return nil }
            // Opened from a station's card, or in another change's place, it goes back to the height from before that one
            let origin = Array(new.path.dropLast())
            if !old.hasStation, !before.contains(where: { $0.path == origin }) { before.append((origin, height)) }
            return lowered
        }
        guard !old.hasStation else { return nil }
        // Also of a sheet that needn't come down: a page opened from the card may take it up
        before.append((new.path, height))
        return height == lowered ? nil : lowered
    }

    /// The map is in use, and the sheet doesn't go back up over it
    public mutating func forget() { before = [] }
}

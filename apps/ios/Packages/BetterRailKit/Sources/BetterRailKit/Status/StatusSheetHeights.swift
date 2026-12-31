/// How high the service status sheet was on the pages from which a station's card opened. The card leaves the map the top
/// of the screen, which the sheet drawn up would hide, so it comes down as the card opens, and goes back up on the page
/// it was opened from, however many were opened from it meanwhile. Any other page leaves the sheet as the rider has it.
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

    /// The height the sheet goes to, if it has to, now that the rider went from one place to another
    public mutating func move(from old: Place, to new: Place, height: Height, lowered: Height) -> Height? {
        let left = before.filter { !new.isOpened(from: $0.path) }
        before.removeAll { !new.isOpened(from: $0.path) }
        guard new.hasStation else { return left.first { $0.path == new.path }?.height }
        guard !old.hasStation else { return nil }
        // Also of a sheet that needn't come down: a page opened from the card may take it up
        before.append((new.path, height))
        return height == lowered ? nil : lowered
    }

    /// The map is in use, and the sheet doesn't go back up over it
    public mutating func forget() { before = [] }
}

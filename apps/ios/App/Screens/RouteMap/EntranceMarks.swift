import BetterRailKit
import BetterRailUI
import CoreLocation
import SwiftUI

/// An entrance of the station the map is on: where its door is, whether it is open, and what its label says of it
struct EntranceMark: Identifiable, Equatable {
    let id: Int
    let coordinate: CLLocationCoordinate2D
    let badge: OpenBadge?
    let name: String
    let state: String?

    /// Nil for one that the station's page doesn't place
    init?(_ entrance: StationEntrance, at clock: WallClock, language: AppLanguage) {
        guard let location = entrance.location else { return nil }
        let state = entrance.openState(at: clock)
        id = entrance.id
        coordinate = CLLocationCoordinate2D(latitude: location.lat, longitude: location.lon)
        badge = state.badge(at: clock)
        name = entrance.name
        self.state = ServiceStatusText(language: language, stations: Stations([])).openBadgeText(state, at: clock)
    }

    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.badge == b.badge && a.name == b.name && a.state == b.state && a.coordinate.latitude == b.coordinate.latitude
            && a.coordinate.longitude == b.coordinate.longitude
    }
}

extension View {
    /// Keeps the entrances on a map as they are now, for the station it is on, when its halls are drawn there
    func readsEntrances(of stationId: String?, for camera: StationModelCamera) -> some View {
        modifier(EntranceReader(stationId: stationId.flatMap { StationModel[$0]?.stationId }, camera: camera))
    }
}

private struct EntranceReader: ViewModifier {
    let stationId: String?
    let camera: StationModelCamera

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appLanguage) private var language
    @State private var entrances: [StationEntrance] = []
    @State private var now = Date.now

    private struct Page: Hashable {
        let stationId: String?
        let language: AppLanguage
    }

    func body(content: Content) -> some View {
        let clock = WallClock(now)
        content
            .onChange(of: entrances.compactMap { EntranceMark($0, at: clock, language: language) }, initial: true) { _, marks in
                if camera.entrances != marks { camera.entrances = marks }
            }
            .task(id: Page(stationId: stationId, language: language)) {
                entrances = []
                guard let stationId else { return }
                now = .now
                for await state in await environment.observeStationPage(stationId: stationId, language: language) {
                    entrances = state.data??.closed == nil ? state.data??.entrances ?? [] : []
                }
            }
            .task(id: stationId) {
                guard stationId != nil else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    now = .now
                }
            }
    }
}

/// An entrance's door on the map, in the colour of its state
struct EntranceDoor: View {
    let badge: OpenBadge?

    var body: some View {
        Image(systemName: badge == .closed ? "door.left.hand.closed" : "door.left.hand.open")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 21, height: 21)
            .background(badge.level.fill, in: .circle)
            .padding(1.5)
            .background(.white, in: .circle)
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
    }
}

/// What a door is called and until when it is open, beside it. It takes no room of its own: it is laid out from the door.
struct EntranceLabel: View {
    /// `highLeft` and `high` are over another that is above, `aboveAndRight` over the door with more of it to the right, and `lowLeft`
    /// under another that is below
    enum Side {
        case aboveLeft, highLeft, above, high, aboveRight, aboveAndRight, belowLeft, lowLeft, belowRight

        fileprivate var alignment: Alignment {
            switch self {
            case .aboveLeft, .highLeft: .bottomTrailing
            case .above, .high: .bottom
            case .aboveRight, .aboveAndRight: .bottomLeading
            case .belowLeft, .lowLeft: .topTrailing
            case .belowRight: .topLeading
            }
        }

        fileprivate var gap: CGSize {
            switch self {
            case .aboveLeft: CGSize(width: -8, height: -14)
            case .highLeft: CGSize(width: -8, height: -56)
            case .above: CGSize(width: 0, height: -15)
            case .high: CGSize(width: 0, height: -73)
            case .aboveRight: CGSize(width: 8, height: -14)
            case .aboveAndRight: CGSize(width: -32, height: -14)
            case .belowLeft: CGSize(width: 10, height: 15)
            case .lowLeft: CGSize(width: 10, height: 57)
            case .belowRight: CGSize(width: -10, height: 15)
            }
        }

        /// What the map needs for the door at a place and for its label, of two lines and as wide as one that says when it opens
        /// - Parameters:
        ///   - widest: what a label may take, if it goes on in a line more
        ///   - margin: how far a label may reach out of the sides of the room for the map's places
        func mark(at place: SIMD2<Double>, in language: AppLanguage, widest: CGFloat?, margin: CGFloat) -> TiltedView.Mark {
            let whole: CGFloat = language == .russian ? 205 : 160
            let width = min(whole, widest ?? whole)
            let height: CGFloat = width < whole ? 68 : 50
            let (left, right) =
                switch self {
                case .aboveLeft, .highLeft, .belowLeft, .lowLeft: (width - gap.width, gap.width)
                case .above, .high: (width / 2, width / 2)
                case .aboveRight, .aboveAndRight, .belowRight: (-gap.width, width + gap.width)
                }
            let (above, below) = gap.height < 0 ? (height - gap.height, 14) : (14, height + gap.height)
            return TiltedView.Mark(place, above: above, below: below, left: max(0, left - margin), right: max(0, right - margin))
        }
    }

    let mark: EntranceMark
    let side: Side
    /// Where a longer one goes on in another line; nil for one that never does
    let widest: CGFloat?
    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Color.clear.frame(width: 0, height: 0).overlay(alignment: side.alignment) { label.offset(side.gap) }
    }

    private var label: some View {
        AtMost(width: widest.map { $0 - 20 }) {
            VStack(alignment: .leading, spacing: 0) {
                Text(mark.name).font(.heebo(13, weight: .bold)).foregroundStyle(colorScheme == .dark ? .white : Color(white: 0.11))
                if let state = mark.state {
                    Text(state).font(.heebo(12, weight: .medium)).foregroundStyle(mark.badge.level.ink)
                }
            }
        }
        .lineLimit(widest == nil ? 1 : 2)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background {
            RoundedRectangle(cornerRadius: 11, style: .continuous).fill(colorScheme == .dark ? Color(white: 0.17) : .white)
                .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .environment(\.layoutDirection, language.layoutDirection)
    }
}

/// As large as what is in it would be by itself, up to a width, whatever room it is given
private struct AtMost: Layout {
    let width: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: nil)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: width, height: nil))
    }
}

extension OpenBadge? {
    fileprivate var level: ServiceStatusLevel {
        switch self {
        case .open: .goodService
        case .closingSoon: .minorDelays
        case .closed: .severeDelays
        case nil: .unknown
        }
    }
}

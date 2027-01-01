import CoreGraphics
import Testing

@testable import BetterRailUI

@Suite("The ground on a tilted map")
struct TiltedViewTests {
    /// The folded Duo's
    private static let size = CGSize(width: 466, height: 678)

    /// What MapKit said of a map with its camera 700 m from its middle, looking there from the south-east
    private static let measured: [(place: SIMD2<Double>, point: CGPoint)] = [
        ([0, 0], CGPoint(x: 233, y: 339)), ([100, 0], CGPoint(x: 327.2, y: 440.6)), ([0, 100], CGPoint(x: 384.3, y: 292.9)),
        ([-100, 0], CGPoint(x: 156.4, y: 256.3)), ([0, -100], CGPoint(x: 64.2, y: 390.5)), ([-150, 150], CGPoint(x: 324, y: 169.4)),
        ([150, -150], CGPoint(x: 85.5, y: 613.8)),
    ]

    private static func isNear(_ a: CGPoint, _ b: CGPoint, _ slack: Double) -> Bool { hypot(a.x - b.x, a.y - b.y) < slack }

    @Test("A place is where MapKit has it", arguments: measured.indices)
    func matchesMapKit(index: Int) throws {
        let view = TiltedView(size: Self.size, heading: 298, pitch: 55, center: .zero, distance: 700)
        let (place, point) = Self.measured[index]
        let found = try #require(view.point(place))
        #expect(Self.isNear(found, point, 1.5))
    }

    /// MapKit keeps the middle of what isn't covered for its camera's own center, without another lens or distance
    @Test("A sheet over the foot of the map only moves it")
    func underASheet() throws {
        let whole = TiltedView(size: Self.size, heading: 298, pitch: 55, center: .zero, distance: 700)
        let up = try #require(whole.place(at: CGPoint(x: 233, y: 189)))
        let view = TiltedView(size: Self.size, heading: 298, pitch: 55, center: -up, distance: 700)
        let measured: [(SIMD2<Double>, CGPoint)] = [
            ([0, 0], CGPoint(x: 233, y: 189)), ([100, 0], CGPoint(x: 309.8, y: 257.8)), ([0, 100], CGPoint(x: 359.8, y: 156.9)),
            ([-150, 150], CGPoint(x: 311.1, y: 68.1)), ([150, -150], CGPoint(x: 116.6, y: 369.2)),
        ]
        for (place, point) in measured {
            let found = try #require(view.point(place))
            #expect(Self.isNear(found, point, 1.5))
        }
    }

    @Test("Goes back from the map to the ground")
    func roundTrip() throws {
        let view = TiltedView(size: Self.size, heading: 298, pitch: 55, center: [40, -25], distance: 520)
        for place in [SIMD2<Double>(0, 0), [120, 30], [-90, 140]] {
            let point = try #require(view.point(place))
            let back = try #require(view.place(at: point))
            #expect(abs(back.x - place.x) < 1e-6 && abs(back.y - place.y) < 1e-6)
        }
        #expect(view.place(at: CGPoint(x: 233, y: -2000)) == nil)
        #expect(view.point([2000, -2000]) == nil)
    }

    @Test("Fits places in a part of the map", arguments: [(298.0, 55.0), (0, 0), (120, 40)])
    func fits(heading: Double, pitch: Double) throws {
        let places: [SIMD2<Double>] = [[-17, -103], [17, -103], [17, 103], [-17, 103], [-200, 105]]
        let room = CGRect(x: 40, y: 110, width: 386, height: 190)
        let view = try #require(TiltedView(fitting: places.map { .init($0) }, in: room, of: Self.size, heading: heading, pitch: pitch))
        let points = places.compactMap(view.point)
        #expect(points.count == places.count)
        let (xs, ys) = (points.map(\.x), points.map(\.y))
        #expect(xs.min()! > room.minX - 0.5 && xs.max()! < room.maxX + 0.5)
        #expect(ys.min()! > room.minY - 0.5 && ys.max()! < room.maxY + 0.5)
        // From side to side, or from top to bottom
        #expect(abs(max((xs.max()! - xs.min()!) / room.width, (ys.max()! - ys.min()!) / room.height) - 1) < 0.01)
    }

    /// The label of an entrance is as large however far away the map is
    @Test("Leaves room for what is over and under a place", arguments: [190.0, 260, 420])
    func fitsLabels(height: Double) throws {
        let marks: [TiltedView.Mark] = [
            .init([-17, -103], below: 63), .init([17, -103]), .init([17, 103], above: 104), .init([-17, 103]), .init([-60, 20], above: 40, below: 40),
        ]
        let room = CGRect(x: 40, y: 60, width: 386, height: height)
        let view = try #require(TiltedView(fitting: marks, in: room, of: Self.size, heading: 50, pitch: 55))
        let points = marks.compactMap { view.point($0.place) }
        #expect(points.count == marks.count)
        let (tops, bottoms) = (zip(points, marks).map { $0.y - $1.above }, zip(points, marks).map { $0.y + $1.below })
        #expect(points.allSatisfy { $0.x > room.minX - 0.5 && $0.x < room.maxX + 0.5 })
        #expect(tops.min()! > room.minY - 0.5 && bottoms.max()! < room.maxY + 0.5)
        #expect(TiltedView(fitting: marks, in: CGRect(x: 40, y: 60, width: 386, height: 90), of: Self.size, heading: 50, pitch: 55) == nil)
    }

    /// So that it doesn't run off the side of the map
    @Test("Leaves room for what is beside a place", arguments: [0.0, 60, 134, 200])
    func fitsLabelsBeside(reach: Double) throws {
        let marks: [TiltedView.Mark] = [.init([-40, -20]), .init([40, -20], left: 10, right: reach), .init([40, 20]), .init([-40, 20], left: 30)]
        let room = CGRect(x: 24, y: 60, width: 354, height: 380)
        let view = try #require(TiltedView(fitting: marks, in: room, of: Self.size, heading: 0, pitch: 55))
        let points = marks.compactMap { view.point($0.place) }
        #expect(points.count == marks.count)
        #expect(abs(zip(points, marks).map { $0.x - $1.left }.min()! - room.minX) < 0.5)
        #expect(abs(zip(points, marks).map { $0.x + $1.right }.max()! - room.maxX) < 0.5)
        #expect(TiltedView(fitting: marks + [.init([0, 0], left: 200, right: 160)], in: room, of: Self.size, heading: 0, pitch: 55) == nil)
        // Each would fit, but not both of them from any distance
        let opposite: [TiltedView.Mark] = [.init([-10, 0], right: 200), .init([10, 0], left: 200)]
        #expect(TiltedView(fitting: opposite, in: room, of: Self.size, heading: 0, pitch: 55) == nil)
    }

    @Test("Takes a rectangle to four corners, and what is in it along")
    func perspective() throws {
        let view = TiltedView(size: Self.size, heading: 298, pitch: 55, center: .zero, distance: 700)
        let ground = CGRect(x: -100, y: -100, width: 200, height: 200)
        let corners = [SIMD2<Double>(-100, -100), [100, -100], [100, 100], [-100, 100]].compactMap(view.point)
        let perspective = try #require(Perspective(ground, to: corners))
        for (place, _) in Self.measured {
            let point = try #require(view.point(place))
            #expect(Self.isNear(perspective.point(CGPoint(x: place.x, y: place.y)), point, 0.001))
        }
        #expect(Perspective(ground, to: Array(repeating: .zero, count: 4)) == nil)
    }

    /// The buildings of a station are placed by any part of the ground the map has its own views around
    @Test("A part of the ground off the middle says where all of it is", arguments: [(298.0, 55.0), (50, 55), (0, 0)])
    func perspectiveOfPart(heading: Double, pitch: Double) throws {
        let view = TiltedView(size: Self.size, heading: heading, pitch: pitch, center: [20, -10], distance: 700)
        let ground = CGRect(x: 50, y: -100, width: 50, height: 50)
        let corners = [SIMD2<Double>(50, -100), [100, -100], [100, -50], [50, -50]].compactMap(view.point)
        let perspective = try #require(Perspective(ground, to: corners))
        for place in [SIMD2<Double>(0, 0), [-100, 100], [75, -75]] {
            #expect(Self.isNear(perspective.point(CGPoint(x: place.x, y: place.y)), try #require(view.point(place)), 0.01))
        }
    }

    @Test("Nothing flat has two corners in one place, or is folded over")
    func perspectiveOfNothing() {
        let square = CGRect(x: 0, y: 0, width: 100, height: 100)
        func perspective(_ corners: (CGFloat, CGFloat)...) -> Perspective? { Perspective(square, to: corners.map { CGPoint(x: $0.0, y: $0.1) }) }
        #expect(perspective((0, 0), (100, 0), (100, 100), (0, 100)) != nil)
        // Seen from behind
        #expect(perspective((100, 0), (0, 0), (0, 100), (100, 100)) != nil)
        #expect(perspective((100, 100), (100, 100), (100, 0), (0, 0)) == nil)
        #expect(perspective((0, 0), (100, 100), (100, 0), (0, 100)) == nil)
        #expect(perspective((0, 0), (100, 0), (20, 20), (0, 100)) == nil)
        #expect(perspective((0, 0), (50, 0), (100, 0), (0, 100)) == nil)
    }
}

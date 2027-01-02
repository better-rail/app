import CoreGraphics
import Foundation

/// What Apple's map shows of the ground when it is turned and tilted: where places on it are on screen, and where the camera has to
/// be for some of them to fill a part of it. MapKit only fits places in a map seen from straight above.
///
/// Its camera is a plain one, with a lens of 30° from the top of the map to its foot, that looks at the middle of all of it, also
/// where bars and sheets cover that. Places are in meters east and north of one near them.
public struct TiltedView: Sendable, Equatable {
    /// The map's, with what is covered of it
    public let size: CGSize
    /// The way the top of the map is, and how far the camera leans back from looking straight down, in degrees
    public let heading: Double
    public let pitch: Double
    /// The place in the middle of the map
    public private(set) var center: SIMD2<Double>
    /// How far the camera is from it, in meters
    public private(set) var distance: Double

    public init(size: CGSize, heading: Double, pitch: Double, center: SIMD2<Double>, distance: Double) {
        self.size = size
        self.heading = heading
        self.pitch = pitch
        self.center = center
        self.distance = distance
    }

    /// What is to be on the map: a place, and the points it needs over, under and beside it, as large from any distance
    public struct Mark: Sendable {
        public let place: SIMD2<Double>
        public let above: CGFloat
        public let below: CGFloat
        public let left: CGFloat
        public let right: CGFloat

        public init(_ place: SIMD2<Double>, above: CGFloat = 0, below: CGFloat = 0, left: CGFloat = 0, right: CGFloat = 0) {
            self.place = place
            self.above = above
            self.below = below
            self.left = left
            self.right = right
        }
    }

    /// As close as the marks fit in `room`, in the middle of it; nil where they don't from any distance
    public init?(fitting marks: [Mark], in room: CGRect, of size: CGSize, heading: Double, pitch: Double) {
        guard marks.count > 1, room.width > 0, room.height > 0, size.height > 0,
            marks.allSatisfy({ $0.above + $0.below < room.height && $0.left + $0.right < room.width })
        else { return nil }
        self.init(
            size: size, heading: heading, pitch: pitch, center: marks.map(\.place).reduce(.zero, +) / Double(marks.count), distance: 1000)
        // The nearer ones grow more than the farther ones as the camera comes closer, so that it takes a few steps
        for _ in 0..<60 {
            let points = marks.compactMap { point($0.place) }
            guard points.count == marks.count,
                let left = zip(points, marks).map({ $0.x - $1.left }).min(), let right = zip(points, marks).map({ $0.x + $1.right }).max(),
                let top = zip(points, marks).map({ $0.y - $1.above }).min(), let bottom = zip(points, marks).map({ $0.y + $1.below }).max()
            else {
                distance *= 2
                continue
            }
            let off = CGPoint(x: (left + right) / 2 - room.midX, y: (top + bottom) / 2 - room.midY)
            let scale = max((right - left) / room.width, (bottom - top) / room.height)
            if abs(scale - 1) < 1e-4, hypot(off.x, off.y) < 0.05 { return }
            guard let next = place(at: CGPoint(x: size.width / 2 + off.x, y: size.height / 2 + off.y)) else {
                distance *= 2
                continue
            }
            center = next
            distance *= scale
        }
        return nil
    }

    /// Of the lens, in points
    public static func focalLength(height: CGFloat) -> Double { height / 2 / tan(15 * .pi / 180) }

    private var focalLength: Double { Self.focalLength(height: size.height) }

    /// To the right and ahead of the camera, along the ground
    private var axes: (right: SIMD2<Double>, ahead: SIMD2<Double>) {
        let turn = heading * .pi / 180
        return (SIMD2(cos(turn), -sin(turn)), SIMD2(sin(turn), cos(turn)))
    }

    /// Where a place is on the map; nil behind the camera
    public func point(_ place: SIMD2<Double>) -> CGPoint? {
        let (off, axes, tilt) = (place - center, axes, pitch * .pi / 180)
        let ahead = (off * axes.ahead).sum()
        let depth = distance + ahead * sin(tilt)
        guard depth > distance / 100 else { return nil }
        return CGPoint(
            x: size.width / 2 + (off * axes.right).sum() * focalLength / depth, y: size.height / 2 - ahead * cos(tilt) * focalLength / depth)
    }

    /// The place at a point of the map; nil above the horizon
    public func place(at point: CGPoint) -> SIMD2<Double>? {
        let (axes, tilt) = (axes, pitch * .pi / 180)
        let up = (size.height / 2 - point.y) / focalLength
        let fall = cos(tilt) - up * sin(tilt)
        guard fall > 0.01 else { return nil }
        let ahead = up * distance / fall
        let right = (point.x - size.width / 2) / focalLength * (distance + ahead * sin(tilt))
        return center + axes.right * right + axes.ahead * ahead
    }
}

/// A flat thing seen at an angle: takes the points of a plane to where they are on screen, by four of them
public struct Perspective: Sendable, Equatable {
    /// (x, y) goes to (a·x + b·y + c, d·x + e·y + f) / (g·x + h·y + 1)
    public let a, b, c, d, e, f, g, h: Double

    /// - Parameters:
    ///   - rect: on the plane
    ///   - corners: where its corners are on screen: top left, top right, bottom right, bottom left. Nil where nothing flat is seen like
    ///     that: with two in one place, or folded over, as with one behind the camera.
    public init?(_ rect: CGRect, to corners: [CGPoint]) {
        guard corners.count == 4, rect.width != 0, rect.height != 0 else { return nil }
        let (p0, p1, p2, p3) = (corners[0], corners[1], corners[2], corners[3])
        /// Which way the outline turns at a corner
        let turns = (0..<4).map { index in
            let (from, at, to) = (corners[index], corners[(index + 1) % 4], corners[(index + 2) % 4])
            return (at.x - from.x) * (to.y - at.y) - (at.y - from.y) * (to.x - at.x)
        }
        guard turns.allSatisfy({ $0 > 1e-9 }) || turns.allSatisfy({ $0 < -1e-9 }) else { return nil }
        // Of the unit square first (Heckbert, "Fundamentals of Texture Mapping and Image Warping")
        let (sx, sy) = (p0.x - p1.x + p2.x - p3.x, p0.y - p1.y + p2.y - p3.y)
        let (dx1, dy1, dx2, dy2) = (p1.x - p2.x, p1.y - p2.y, p3.x - p2.x, p3.y - p2.y)
        let area = dx1 * dy2 - dx2 * dy1
        guard abs(area) > 1e-9 else { return nil }
        let (u, v) = ((sx * dy2 - dx2 * sy) / area, (dx1 * sy - sx * dy1) / area)
        let (ax, bx) = (p1.x - p0.x + u * p1.x, p3.x - p0.x + v * p3.x)
        let (ay, by) = (p1.y - p0.y + u * p1.y, p3.y - p0.y + v * p3.y)
        // The square is the rect, moved and scaled
        let (w, h, x, y) = (rect.width, rect.height, rect.minX, rect.minY)
        let one = 1 - u * x / w - v * y / h
        guard abs(one) > 1e-9 else { return nil }
        self.a = ax / w / one
        self.b = bx / h / one
        self.c = (p0.x - ax * x / w - bx * y / h) / one
        self.d = ay / w / one
        self.e = by / h / one
        self.f = (p0.y - ay * x / w - by * y / h) / one
        self.g = u / w / one
        self.h = v / h / one
    }

    public func point(_ point: CGPoint) -> CGPoint {
        let depth = g * point.x + h * point.y + 1
        return CGPoint(x: (a * point.x + b * point.y + c) / depth, y: (d * point.x + e * point.y + f) / depth)
    }
}

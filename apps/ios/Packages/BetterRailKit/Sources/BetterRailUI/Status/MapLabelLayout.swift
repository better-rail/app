import CoreGraphics

/// Where the names of stations go on a small still map, clear of the marks, the line and each other. MapKit leaves out
/// a name of its own that is in the way of another mark, and on a stretch of close stations that was most of them.
public enum MapLabelLayout {
    /// What a name over a mark costs
    private static let blocked: CGFloat = 500

    /// The centre of each name, in the order given; nil for one there is no clear place for. A few names are placed by
    /// weighing every way to place them together, more of them one after the other, the first ones choosing first.
    /// - Parameters:
    ///   - names: each one's mark and its size
    ///   - marks: the centres of all the marks on the map
    ///   - line: points along the line, close enough together that a name can't slip between two
    ///   - bounds: the part of the map names may use
    ///   - markSize: the room a name leaves around its own mark
    ///   - markWidth: how wide the marks are, for names to keep off the others; as wide as that room by default
    public static func centers(
        of names: [(mark: CGPoint, size: CGSize)], marks: [CGPoint], line: [CGPoint], in bounds: CGRect,
        markSize: CGFloat = 18, markWidth: CGFloat? = nil
    ) -> [CGPoint?] {
        let options = names.map { name in
            candidates(for: name.size, at: name.mark, markSize: markSize).enumerated().map { rank, rect in
                (rect: rect, cost: cost(rect, name.mark, marks, line, bounds, markWidth ?? markSize) + CGFloat(rank))
            }
        }
        func overlaps(_ rect: CGRect, _ others: [CGRect]) -> Int {
            others.count { $0.insetBy(dx: -2, dy: -1).intersects(rect) }
        }
        guard names.count <= 4 else {
            var placed: [CGRect] = []
            return options.map { options in
                let clear = options.filter { $0.cost < blocked && overlaps($0.rect, placed) == 0 }
                guard let choice = clear.min(by: { $0.cost < $1.cost }) else { return nil }
                placed.append(choice.rect)
                return CGPoint(x: choice.rect.midX, y: choice.rect.midY)
            }
        }
        var best: (rects: [CGRect], cost: CGFloat) = ([], .infinity)
        func place(_ rects: [CGRect], _ cost: CGFloat) {
            guard cost < best.cost else { return }
            guard rects.count < options.count else {
                best = (rects, cost)
                return
            }
            for option in options[rects.count] {
                place(rects + [option.rect], cost + option.cost + CGFloat(overlaps(option.rect, rects)) * 2000)
            }
        }
        place([], 0)
        return best.rects.map { CGPoint(x: $0.midX, y: $0.midY) }
    }

    /// Beside the mark, over and under it, and at its corners, the ones read most easily first
    private static func candidates(for size: CGSize, at mark: CGPoint, markSize: CGFloat) -> [CGRect] {
        let reach = markSize / 2 + 2
        let (left, right) = (mark.x - reach - size.width, mark.x + reach)
        let (over, under) = (mark.y - reach - size.height, mark.y + reach)
        let (middleX, middleY) = (mark.x - size.width / 2, mark.y - size.height / 2)
        return [
            CGPoint(x: left, y: middleY), CGPoint(x: right, y: middleY), CGPoint(x: middleX, y: over),
            CGPoint(x: middleX, y: under), CGPoint(x: left, y: over), CGPoint(x: right, y: over),
            CGPoint(x: left, y: under), CGPoint(x: right, y: under),
        ].map { CGRect(origin: $0, size: size) }
    }

    /// How much is in the way of a name there: the map's edge and the marks count for more than the line, and a place
    /// where the name could be the next mark's for less
    private static func cost(
        _ rect: CGRect, _ mark: CGPoint, _ marks: [CGPoint], _ line: [CGPoint], _ bounds: CGRect, _ markWidth: CGFloat
    ) -> CGFloat {
        let inside = rect.intersection(bounds)
        let outside = rect.width * rect.height - (inside.isNull ? 0 : inside.width * inside.height)
        let overMarks = marks.count {
            CGRect(x: $0.x - markWidth / 2, y: $0.y - markWidth / 2, width: markWidth, height: markWidth).intersects(rect)
        }
        let overLine = line.contains { rect.insetBy(dx: -3, dy: -3).contains($0) }
        func distance(_ point: CGPoint) -> CGFloat {
            hypot(max(rect.minX - point.x, 0, point.x - rect.maxX), max(rect.minY - point.y, 0, point.y - rect.maxY))
        }
        let own = distance(mark)
        let isAmbiguous = marks.contains { $0 != mark && distance($0) < own + 6 }
        return outside * 10 + CGFloat(overMarks) * blocked + (overLine ? 100 : 0) + (isAmbiguous ? 50 : 0)
    }
}

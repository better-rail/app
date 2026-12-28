import CoreGraphics
import Testing

@testable import BetterRailUI

struct MapLabelLayoutTests {
    private let bounds = CGRect(x: 0, y: 0, width: 300, height: 300)
    private let size = CGSize(width: 80, height: 18)

    private func rects(_ marks: [CGPoint], line: [CGPoint]) -> [CGRect] {
        MapLabelLayout.centers(of: marks.map { ($0, size) }, marks: marks, line: line, in: bounds)
            .compactMap(\.self).map { CGRect(x: $0.x - size.width / 2, y: $0.y - size.height / 2, width: size.width, height: size.height) }
    }

    @Test(arguments: [CGVector(dx: 0, dy: 1), CGVector(dx: 1, dy: 0), CGVector(dx: 0.7, dy: 0.7), CGVector(dx: 0.7, dy: -0.7)])
    func namesOfCloseStationsKeepClearOfEachOther(way: CGVector) {
        func point(_ along: CGFloat) -> CGPoint { CGPoint(x: 150 + way.dx * along, y: 150 + way.dy * along) }
        // Two stations close together at either end
        let marks = [-80, -100, 80, 100].map { point(CGFloat($0)) }
        let line = stride(from: CGFloat(-110), through: 110, by: 4).map(point)
        let names = rects(marks, line: line)
        #expect(names.count == 4)
        for (index, name) in names.enumerated() {
            #expect(bounds.contains(name))
            #expect(!names[(index + 1)...].contains { $0.intersects(name) })
            #expect(!marks.contains { name.contains($0) })
            #expect(!line.contains { name.contains($0) })
        }
    }

    @Test func aNameWithNoRoomOnTheLeftGoesToTheRight() {
        #expect(rects([CGPoint(x: 20, y: 150)], line: [])[0].minX > 20)
        #expect(rects([CGPoint(x: 150, y: 150)], line: [])[0].maxX < 150)
    }

    @Test func aNameStaysLevelWithItsMarkBetweenCloseOnes() {
        // Tel Aviv from HaHagana to the university, with a name for HaShalom: set higher, it reads as the university's
        let marks = [(145, 164), (150, 150), (153.5, 142.5), (157, 128)].map { CGPoint(x: $0.0, y: $0.1) }
        func center(markWidth: CGFloat?) -> CGPoint? {
            MapLabelLayout.centers(
                of: [(marks[1], CGSize(width: 80, height: 26))], marks: marks, line: marks, in: bounds, markWidth: markWidth)[0]
        }
        #expect(center(markWidth: 11)?.y == 150)
        #expect(center(markWidth: nil)?.y != 150)
    }

    @Test func manyNamesLeaveOutTheOnesWithoutAPlace() {
        let marks = (0..<12).map { CGPoint(x: 150, y: 90 + CGFloat($0) * 9) }
        let names = rects(marks, line: marks)
        #expect((2..<12).contains(names.count))
        for (index, name) in names.enumerated() {
            #expect(!names[(index + 1)...].contains { $0.intersects(name) })
        }
    }
}

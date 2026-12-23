import CoreGraphics
import Testing

@testable import BetterRailUI

struct StationPhotosTests {
    @Test func scalesDownToFillTheFrameAndNeverUp() {
        let photo = CGSize(width: 1600, height: 1200)
        #expect(StationPhotos.scaledDown(photo, toFill: CGSize(width: 300, height: 300)) == CGSize(width: 400, height: 300))
        #expect(StationPhotos.scaledDown(photo, toFill: CGSize(width: 800, height: 300)) == CGSize(width: 800, height: 600))
        #expect(StationPhotos.scaledDown(photo, toFill: CGSize(width: 2000, height: 300)) == photo)
    }
}

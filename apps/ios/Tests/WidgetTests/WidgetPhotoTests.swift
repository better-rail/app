import BetterRailKit
import BetterRailUI
import Testing
import UIKit

struct WidgetPhotoTests {
    /// WidgetKit leaves a widget blank when an image in it has over 4.4 times the widget's own pixels: in pixels, the
    /// small and medium widgets of an iPhone SE and an iPhone 18 Pro
    @Test(arguments: [
        CGSize(width: 292, height: 292), CGSize(width: 638, height: 292),
        CGSize(width: 510, height: 510), CGSize(width: 1092, height: 510),
    ])
    func everyStationPhotoFitsTheWidget(widget: CGSize) throws {
        let stations = try Stations.current.get().all.filter { StationPhotos.uiImage(for: $0.id) != nil }
        #expect(!stations.isEmpty)
        for station in stations {
            let original = try #require(StationPhotos.uiImage(for: station.id)?.cgImage)
            let photo = try #require(StationPhotos.widgetImage(for: station.id, filling: widget)?.cgImage)
            #expect(CGFloat(photo.width * photo.height) < 4.4 * widget.width * widget.height, "\(station.id)")
            // Sharp: it covers the widget, unless the original doesn't
            #expect(photo.width >= min(original.width, Int(widget.width)), "\(station.id)")
            #expect(photo.height >= min(original.height, Int(widget.height)), "\(station.id)")
        }
    }
}

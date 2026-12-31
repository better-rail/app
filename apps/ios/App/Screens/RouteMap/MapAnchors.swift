import CoreLocation
import SwiftUI

/// Where a map is showing some places this frame. What it says of a place is of the camera it is about to draw, a frame ahead of the
/// picture on screen; its own views it moves along with the picture.
@MainActor final class MapAnchors<ID: Hashable> {
    private struct Held {
        weak var view: UIView?
        let coordinate: CLLocationCoordinate2D
        let since: TimeInterval
    }

    private var views: [ID: Held] = [:]

    fileprivate func register(_ view: UIView, for id: ID, at coordinate: CLLocationCoordinate2D) {
        if let held = views[id], held.view === view, held.coordinate.latitude == coordinate.latitude,
            held.coordinate.longitude == coordinate.longitude
        {
            return
        }
        // One the map uses again for another place is no longer where it was
        views = views.filter { $0.value.view != nil && $0.value.view !== view }
        views[id] = Held(view: view, coordinate: coordinate, since: CACurrentMediaTime())
    }

    /// In its window; nil where the map has no view of it
    func point(of id: ID) -> CGPoint? {
        // One put up or moved elsewhere this moment isn't in its place yet
        guard let held = views[id], CACurrentMediaTime() - held.since > 0.05, let view = held.view, view.window != nil else { return nil }
        return view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    }
}

/// Nothing to see: the map's own view of a place, as what an annotation there shows
struct MapAnchorView<ID: Hashable>: UIViewRepresentable {
    let id: ID
    let coordinate: CLLocationCoordinate2D
    let anchors: MapAnchors<ID>

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { anchors.register(view, for: id, at: coordinate) }
}

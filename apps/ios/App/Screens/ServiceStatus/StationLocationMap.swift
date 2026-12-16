import BetterRailKit
import BetterRailUI
import MapKit
import SwiftUI

/// `components/station-map.tsx`: where the station is: a still map centred on it, its entrances as dots, and the
/// station's pin. The whole box is the way into Apple Maps.
struct StationLocationMap: View {
    let name: String
    let coordinate: CLLocationCoordinate2D
    var entrances: [StationEntrance] = []

    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: openInMaps) {
            Map(
                initialPosition: .region(
                    MKCoordinateRegion(
                        center: coordinate, span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008))),
                interactionModes: []
            ) {
                ForEach(entrances.filter { $0.location != nil }) { entrance in
                    if let location = entrance.location {
                        Annotation(
                            "", coordinate: CLLocationCoordinate2D(latitude: location.lat, longitude: location.lon),
                            anchor: .center
                        ) {
                            Circle().fill(.white).frame(width: 12, height: 12)
                                .overlay { Circle().strokeBorder(theme.colors.primary, lineWidth: 3) }
                        }
                    }
                }
                Annotation("", coordinate: coordinate, anchor: .center) {
                    Circle().fill(theme.colors.primary).frame(width: 28, height: 28)
                        .overlay { Circle().strokeBorder(.white, lineWidth: 3) }
                        .overlay { Circle().fill(.white).frame(width: 8, height: 8) }
                        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                }
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            .allowsHitTesting(false)
            .frame(height: 180)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.black.opacity(0.75), in: .circle)
                    .padding(Spacing[3])
            }
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .contentShape(.rect(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.85))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Localized.string("serviceStatus.station.openInMaps"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("station-map")
    }

    private func openInMaps() {
        let item = MKMapItem(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude), address: nil)
        item.name = name
        item.openInMaps()
    }
}

#if DEBUG
#Preview("Station map") {
    StationLocationMap(name: "Tel Aviv Savidor", coordinate: CLLocationCoordinate2D(latitude: 32.0837, longitude: 34.7982))
        .padding()
}
#endif

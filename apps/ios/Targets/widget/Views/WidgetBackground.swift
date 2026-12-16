import BetterRailUI
import SwiftUI

/// The origin station's photo under a dark scrim
struct WidgetBackground: View {
    var stationId: String
    /// Fills the container when nil; the large widget passes its hero band height.
    var height: CGFloat? = nil

    var body: some View {
        ZStack {
            if let image = StationPhotos.image(for: stationId) {
                image
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxHeight: height ?? .infinity)
                    .clipped()
            }

            Rectangle()
                .foregroundColor(Color(.sRGB, red: 0, green: 0, blue: 0, opacity: 0.81))
        }
    }
}

import BetterRailUI
import SwiftUI

/// The origin station's photo under a dark scrim, filling the frame it's given
struct WidgetBackground: View {
    var stationId: String
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        ZStack {
            GeometryReader { geometry in
                let size = geometry.size
                let pixels = CGSize(width: size.width * displayScale, height: size.height * displayScale)
                if let image = StationPhotos.widgetImage(for: stationId, filling: pixels) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipped()
                }
            }

            Rectangle()
                .foregroundColor(Color(.sRGB, red: 0, green: 0, blue: 0, opacity: 0.81))
        }
    }
}

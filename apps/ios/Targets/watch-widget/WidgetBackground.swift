import SwiftUI

/// The RN build's watch widget had no station photos to draw under this; linking BetterRailUI for them would copy its
/// resources into the extension too
struct WidgetBackground: View {
  var body: some View {
    Rectangle()
      .foregroundColor(Color(.sRGB, red: 0, green: 0, blue: 0, opacity: 0.81))
  }
}

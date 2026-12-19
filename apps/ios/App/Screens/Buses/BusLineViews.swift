import BetterRailKit
import BetterRailUI
import SwiftUI

/// A bus line's number on its operator's brand colour, as on the bus's own sign. A line whose operator has no colour
/// (or a saved line that isn't running) gets the timeline glyphs' grey. Every badge of a size is as wide as the
/// others, so what follows one starts at the same place on every row; a long number ("142א") shrinks inside it. The
/// number reads left to right in every language, as on the sign.
struct BusLineBadge: View {
    let line: String
    /// "#RRGGBB"
    var color: String?
    var size: CGFloat = 16

    var body: some View {
        let fill = BusBadgeColor(hex: color)
        Text(verbatim: NativeStrings.ltr(line))
            .font(.system(size: size, weight: .bold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundStyle(fill.text)
            .padding(.horizontal, size * 0.2)
            .frame(width: Self.width(size: size), height: (size * 1.6).rounded())
            .background(fill.background, in: .rect(cornerRadius: size * 0.4, style: .continuous))
            // A hairline keeps a dark brand colour apart from a dark ground, and a pale one from a light ground
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.4, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
            }
            .dynamicTypeSize(...Typography.maxDynamicTypeSize)
            .accessibilityLabel(NativeStrings.string("buses.line", line))
    }

    /// Room for three digits at full size
    static func width(size: CGFloat) -> CGFloat { (size * 2.85).rounded() }
}

/// A badge's fill from the server's "#RRGGBB", and the text that reads on it
struct BusBadgeColor {
    let background: Color
    let text: Color

    init(hex: String?) {
        guard let hex, hex.count == 7, hex.hasPrefix("#"), let rgb = UInt32(hex.dropFirst(), radix: 16) else {
            background = DynamicColor(light: .argb(0xFF55_5555), dark: .argb(0xFF8E_8E93)).color
            text = .white
            return
        }
        let red = Double((rgb >> 16) & 0xFF) / 255
        let green = Double((rgb >> 8) & 0xFF) / 255
        let blue = Double(rgb & 0xFF) / 255
        let luminance = Self.luminance(red, green, blue)
        // A pale colour (yellow) keeps black text; any other gets white, deepened until it reads at 4.5:1 (WCAG AA)
        if luminance >= 0.4 {
            background = Color(red: red, green: green, blue: blue)
            text = .black
            return
        }
        var scale = 1.0
        while Self.luminance(red * scale, green * scale, blue * scale) > 0.183 { scale -= 0.02 }
        background = Color(red: red * scale, green: green * scale, blue: blue * scale)
        text = .white
    }

    /// WCAG relative luminance of an sRGB colour
    private static func luminance(_ red: Double, _ green: Double, _ blue: Double) -> Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}

/// A menu of apps to open something in. Until the rider picked one, a tap shows the menu; after, a tap opens in their
/// app and a touch-and-hold shows the menu, their app checked, to pick another.
struct AppMenu<App: Hashable, Label: View>: View {
    var title: String?
    let apps: [App]
    let preferred: App?
    let name: (App) -> String
    let onPick: (App) -> Void
    @ViewBuilder var label: Label

    var body: some View {
        if let preferred {
            Menu { items } label: { label } primaryAction: { onPick(preferred) }
        } else {
            Menu { items } label: { label }
        }
    }

    @ViewBuilder private var items: some View {
        let buttons = ForEach(apps, id: \.self) { app in
            Button { onPick(app) } label: {
                if app == preferred { SwiftUI.Label(name(app), systemImage: "checkmark") } else { Text(name(app)) }
            }
        }
        if let title { Section(title) { buttons } } else { buttons }
    }
}

extension TransitApp {
    /// The app's name, as its makers write it
    var title: String { NativeStrings.string("buses.app.\(rawValue)") }
}

extension MapsApp {
    var title: String {
        switch self {
        case .apple: NativeStrings.string("buses.app.appleMaps")
        case .google: NativeStrings.string("buses.app.googleMaps")
        }
    }
}

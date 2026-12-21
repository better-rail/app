import BetterRailKit
import BetterRailUI
import SwiftUI

/// A disruption on the lines between the list's two stations, on the part of them the rider travels: a short tinted
/// glass card at the foot of the list with a status glyph, the first disruption's headline and line, and tap-through
/// to the line's page. Nothing when there is none. (RN's `service-disruption-banner.tsx` stood on the home screen.)
struct RouteListDisruptionCard: View {
    /// The route's disruptions, the first one shown (`UserLines.disruptions`)
    let disruptions: [UserDisruption]
    var action: (UserDisruption) -> Void = { _ in }

    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    /// Deeper crimson for dark mode so `.glassProminent` reads as rich red with white text rather than salmon
    private static let darkRedAlert = ColorToken.argb(0xFFB4_1E22)

    var body: some View {
        if let first = disruptions.first {
            let text = ServiceStatusText(language: language, stations: (try? Stations.current.get()) ?? Stations([]))
            let headline = text.disruptionTitle(first.disruption)
            let lineName = text.lineName(first.status)
            let title = "\(headline) · \(lineName)"
            // No trains on the rider's stretch reads as an alert: red, whatever the line's level.
            // On a full glass card in dark mode, the pastel dark tokens wash out, so use rich deep fills instead.
            let isRedAlert = first.disruption.kind.stopsService || first.disruption.level == .severeDelays
            let tintToken: ColorToken =
                if isRedAlert {
                    colorScheme == .dark ? Self.darkRedAlert : ServiceStatusLevel.severeDelays.fill.light
                } else {
                    first.disruption.level.fill.light
                }

            Button {
                action(first)
            } label: {
                HStack(spacing: Spacing[3]) {
                    Image(systemName: Self.symbolName(for: first.disruption.kind))
                        .font(.system(size: 26, weight: .medium))
                        .accessibilityHidden(true)

                    // What's wrong leads; the line it's on sits under it, smaller
                    VStack(alignment: .leading, spacing: 0) {
                        Text(headline)
                            .font(.heebo(16, weight: .bold))
                        Text(lineName)
                            .font(.heebo(13, weight: .medium))
                            .opacity(0.88)
                    }
                    .lineLimit(1)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .foregroundStyle(Self.ink(on: tintToken))
                .padding(.vertical, 10)
                .padding(.horizontal, Spacing[4])
                .frame(minHeight: 56)
            }
            .buttonStyle(.tintedGlass(tintToken.color(for: colorScheme), in: .roundedRectangle(16)))
            .dynamicTypeSize(...Typography.maxDynamicTypeSize)
            .padding(.horizontal, Spacing[4])
            // A move, never a fade: glass under a faded container doesn't render
            .visualEffect { [isShown] content, proxy in
                content.offset(y: isShown ? 0 : proxy.size.height + proxy.safeAreaInsets.bottom)
            }
            .onAppear {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { isShown = true }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title), \(text.levelLabel(first.disruption.level))")
            .accessibilityHint(Localized.string("serviceStatus.lineDetails"))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("route-list-disruption")
        }
    }

    private static func symbolName(for kind: DisruptionKind) -> String {
        kind.stopsService ? "nosign" : "exclamationmark.triangle"
    }

    /// White or near-black, whichever has the higher WCAG contrast on the level's colour
    private static func ink(on token: ColorToken) -> Color {
        guard case .argb(let argb) = token else { return .white }
        let linear = { (shift: UInt32) -> Double in
            let c = Double((argb >> shift) & 0xFF) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
        let onWhite = 1.05 / (luminance + 0.05), onDark = (luminance + 0.05) / 0.062
        return onWhite >= onDark ? .white : Color(red: 0.11, green: 0.11, blue: 0.12)
    }
}

#if DEBUG
#Preview("Disruption card") {
    RouteListDisruptionCard(
        disruptions: UserLines.disruptions(
            in: StatusFixtures.snapshot,
            routes: [UserRoute(originId: "9800", destinationId: "5900"), UserRoute(originId: "5000", destinationId: "6300")]))
        .appLanguage(.english)
}
#endif

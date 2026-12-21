import BetterRailKit
import BetterRailUI
import SwiftUI

/// A disruption on the lines between the list's two stations, on the part of them the rider travels: a short glass
/// card tinted in its level's colour at the foot of the list, naming the first one and opening the line's page.
/// Nothing when there is none. (RN's `service-disruption-banner.tsx` stood on the home screen.)
struct RouteListDisruptionCard: View {
    /// The route's disruptions, the first one shown (`UserLines.disruptions`)
    let disruptions: [UserDisruption]
    var action: (UserDisruption) -> Void = { _ in }

    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    var body: some View {
        if let first = disruptions.first {
            let text = ServiceStatusText(language: language, stations: (try? Stations.current.get()) ?? Stations([]))
            let headline = text.disruptionTitle(first.disruption)
            let lineName = text.lineName(first.status)
            let title = "\(headline) · \(lineName)"
            // No trains on the rider's stretch reads as an alert: red, whatever the line's level
            let fill =
                first.disruption.kind.stopsService ? ServiceStatusLevel.severeDelays.fill : first.disruption.level.fill
            let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
            Button {
                action(first)
            } label: {
                // What's wrong leads; the line it's on sits under it, smaller
                VStack(alignment: .leading, spacing: 0) {
                    Text(headline)
                        .font(.heebo(17, weight: .bold))
                    Text(lineName)
                        .font(.heebo(13, weight: .medium))
                        .opacity(0.85)
                }
                .lineLimit(1)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, Spacing[2])
                .foregroundStyle(Self.ink(on: colorScheme == .dark ? fill.dark : fill.light))
                .padding(.horizontal, Spacing[4])
                .frame(minHeight: 56)
                .contentShape(shape)
                .glassEffect(.regular.tint(fill.color(for: colorScheme)).interactive(), in: shape)
            }
            .buttonStyle(.plain)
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

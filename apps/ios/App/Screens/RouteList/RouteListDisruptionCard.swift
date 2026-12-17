import BetterRailKit
import BetterRailUI
import SwiftUI

/// A disruption on the lines between the list's two stations, on the part of them the rider travels: a glass card at
/// the foot of the list, as the warning for another hour or day is. It shows the first disruption with the line's
/// colour down its edge, counts the rest, and opens the line's page. Nothing when there is none.
/// (RN's `service-disruption-banner.tsx` stood on the home screen, for the favourites' lines too.)
struct RouteListDisruptionCard: View {
    /// The route's disruptions, the first one shown (`UserLines.disruptions`)
    let disruptions: [UserDisruption]
    var action: (UserDisruption) -> Void = { _ in }

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    var body: some View {
        if let first = disruptions.first {
            let text = ServiceStatusText(language: language, stations: (try? Stations.current.get()) ?? Stations([]))
            let title = "\(text.disruptionTitle(first.disruption)) · \(text.lineName(first.status))"
            let summary = text.disruptionSummary(first.disruption) ?? text.levelLabel(first.disruption.level)
            let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
            Button {
                action(first)
            } label: {
                HStack(spacing: 0) {
                    // The line's colour stands for the line: its id is internal
                    Rectangle().fill((RailLines.line(first.status.lineId)?.fill ?? first.status.line?.fill)?.color ?? .gray)
                        .frame(width: 6)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: Spacing[2]) {
                            Circle().fill(first.disruption.level.fill).frame(width: 10, height: 10)
                                .accessibilityHidden(true)
                            Text(title)
                                .font(.heebo(14, weight: .bold))
                                .lineLimit(1)
                        }
                        Text(summary)
                            .font(.heebo(14))
                            .lineLimit(2)
                        if disruptions.count > 1 {
                            Text(Localized.string("serviceStatus.moreDisruptions", disruptions.count - 1))
                                .font(.heebo(13))
                                .foregroundStyle(theme.colors.label)
                        }
                    }
                    .foregroundStyle(theme.colors.text)
                    .multilineTextAlignment(.leading)
                    .padding(.vertical, Spacing[3])
                    .padding(.horizontal, Spacing[3])
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.colors.label)
                        .padding(.trailing, Spacing[4])
                        .accessibilityHidden(true)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 64)
                .clipShape(shape)
                .contentShape(shape)
                .glassEffect(.regular.interactive(), in: shape)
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
            .accessibilityLabel("\(title). \(summary)")
            .accessibilityHint(Localized.string("serviceStatus.lineDetails"))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("route-list-disruption")
        }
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

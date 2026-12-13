import BetterRailKit
import BetterRailUI
import SwiftUI

// The planner's Service Status items (`planner-screen-header.tsx`, `service-disruption-banner.tsx`).

/// The status icon as a traffic light: green while all is well, orange for minor delays, red for worse; the header's
/// usual tint while the status isn't known
struct ServiceStatusButton: View {
    /// The whole network's level, once the status is in
    let level: ServiceStatusLevel?
    var action: () -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        let light = TrafficLight(level)
        Button(action: action) {
            // RN's route.png
            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(
                    light.map { StatusColors.fill(ServiceStatusLevel(rawValue: $0.rawValue) ?? .unknown).color }
                        ?? theme.colors.accentText.color.opacity(0.7)
                )
                .frame(width: 25, height: 25)
                .contentShape(.rect)
        }
        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.8))
        .accessibilityLabel(
            [Localized.string("serviceStatus.title"), level.map(StatusText.levelLabel)].compactMap(\.self)
                .joined(separator: ", ")
        )
        .accessibilityIdentifier("open-service-status-button")
    }
}

/// A word on the home screen when something is wrong on a line the rider travels (the route being planned, a
/// favourite): the worst of it, with the line's colour down its edge. Tap it for the line's status. Nothing when all
/// is well.
struct ServiceDisruptionBanner: View {
    /// The rider's disruptions, worst first
    let disruptions: [UserDisruption]
    let onOpen: (UserDisruption) -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        if let first = disruptions.first {
            let status = first.status
            let disruption = first.disruption
            let lineColor = RailLines.bundled[status.lineId]?.color ?? status.line.color
            let title = "\(StatusText.disruptionTitle(disruption)) · \(StatusText.lineName(status))"
            let summary = StatusText.disruptionSummary(disruption) ?? StatusText.levelLabel(disruption.level)
            let more = disruptions.count - 1
            Button { onOpen(first) } label: {
                HStack(spacing: 0) {
                    Rectangle().fill(DynamicColor.hex(lineColor)).frame(width: 5)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Circle().fill(StatusColors.fill(disruption.level)).frame(width: 8, height: 8)
                            Text(title).font(.heebo(15, weight: .semibold)).foregroundStyle(theme.colors.text)
                                .lineLimit(1)
                        }
                        Text(summary).font(.heebo(14)).foregroundStyle(theme.colors.text).lineLimit(2)
                        if more > 0 {
                            Text(Localized.string("serviceStatus.moreDisruptions", more)).font(.heebo(13))
                                .foregroundStyle(theme.colors.label)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .padding(.horizontal, Spacing[3])
                    .padding(.vertical, 10)
                    Spacer(minLength: 0)
                }
                .fixedSize(horizontal: false, vertical: true)
                .background(theme.colors.secondaryBackground)
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                .contentShape(.rect)
            }
            .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title). \(summary)")
            .accessibilityHint(Localized.string("serviceStatus.lineDetails"))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("service-disruption-banner")
        }
    }
}

#Preview("Planner status items") {
    let snapshot = SimulatedServiceStatus.snapshot()
    VStack(spacing: 16) {
        ServiceStatusButton(level: .minorDelays) {}
        ServiceDisruptionBanner(
            disruptions: RailLines.bundled.userDisruptions(
                snapshot, routes: [UserRoute(originId: "3700", destinationId: "2300")]),
            onOpen: { _ in })
    }
    .padding()
    .appLanguage(.hebrew)
}

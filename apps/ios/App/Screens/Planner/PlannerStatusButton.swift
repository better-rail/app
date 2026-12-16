import BetterRailKit
import BetterRailUI
import SwiftUI

/// `planner-screen-header.tsx`'s status icon: the way into the service status, in the network's traffic-light colour
/// (green while all is well, amber for minor delays, red for anything worse) and the bar's usual colour while nothing
/// is known.
struct PlannerStatusButton: View {
    /// The network's level, nil until it is known
    let level: ServiceStatusLevel?
    var action: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language

    var body: some View {
        let light = level?.trafficLight
        Button(action: action) {
            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(light.map { $0.fill.color } ?? theme.colors.accentText.color.opacity(0.7))
                .frame(width: 25, height: 25)
                .contentShape(.rect)
        }
        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.8))
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(light.map { "open-service-status-button-\($0.rawValue)" } ?? "open-service-status-button")
    }

    private var accessibilityLabel: String {
        let title = Localized.string("serviceStatus.title")
        guard let level else { return title }
        return "\(title), \(Localized.string("serviceStatus.levels.\(level.rawValue)"))"
    }
}

#if DEBUG
#Preview("Status button") {
    HStack {
        PlannerStatusButton(level: .goodService) {}
        PlannerStatusButton(level: .minorDelays) {}
        PlannerStatusButton(level: .partSuspended) {}
        PlannerStatusButton(level: nil) {}
    }
    .padding()
    .appLanguage(.english)
}
#endif

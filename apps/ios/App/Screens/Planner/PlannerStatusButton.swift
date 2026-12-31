import BetterRailKit
import BetterRailUI
import SwiftUI

/// `planner-screen-header.tsx`'s status icon: the way into the service status, amber for minor delays and red for
/// anything worse in the rider's way (`UserLines.alertLevel`), and the bar's usual colour otherwise, so trouble
/// elsewhere on the network doesn't sound an alarm.
struct PlannerStatusButton: View {
    /// The worst trouble in the rider's way as a traffic light, nil while there is none
    let level: ServiceStatusLevel?
    var action: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language

    var body: some View {
        let light = level?.trafficLight
        Button(action: action) {
            // Outlined at the gear's size and weight, so the two read as a pair
            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                .font(.system(size: 18, weight: .regular))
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
        PlannerStatusButton(level: .minorDelays) {}
        PlannerStatusButton(level: .partSuspended) {}
        PlannerStatusButton(level: nil) {}
    }
    .padding()
    .appLanguage(.english)
}
#endif

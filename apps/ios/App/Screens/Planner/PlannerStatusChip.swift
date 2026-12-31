import BetterRailKit
import BetterRailUI
import SwiftUI

/// The way into the service status, over the planner's title: how the network is running, in a word, like the chip over
/// the unfolded Duo's map (`LineStatusChip`), or only its sign where there is no room for more. RN has a small icon there
/// (`planner-screen-header.tsx`).
struct PlannerStatusChip: View {
    /// Nil until it is known, and for good where the server has none: the chip then has the page's name
    let status: ServiceStatusSnapshot?
    var action: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language

    var body: some View {
        ViewThatFits(in: .horizontal) {
            chip.labelStyle(.titleAndIcon)
            chip.labelStyle(.iconOnly)
        }
    }

    private var chip: some View {
        Button(action: action) {
            NetworkStatusLabel(status: status)
                .font(.heebo(15, weight: .medium))
                .foregroundStyle(theme.colors.text)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Spacing[3])
                .padding(.vertical, Spacing[2])
                .contentShape(.capsule)
                .glassEffect(.regular.interactive(), in: .capsule)
                .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(status.map { "open-service-status-\($0.headlineLevel.rawValue)" } ?? "open-service-status")
    }

    private var accessibilityLabel: String {
        let title = Localized.string("serviceStatus.title")
        guard let status else { return title }
        return "\(title), \(NetworkStatusLabel.text(status, language: language))"
    }
}

#if DEBUG
#Preview("Status chip") {
    VStack(alignment: .leading) {
        PlannerStatusChip(status: StatusFixtures.snapshot) {}
        PlannerStatusChip(status: StatusFixtures.snapshot) {}.frame(width: 60)
        PlannerStatusChip(status: nil) {}
    }
    .padding()
    .appLanguage(.english)
}
#endif

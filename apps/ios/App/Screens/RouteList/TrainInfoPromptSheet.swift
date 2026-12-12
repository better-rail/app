import BetterRailKit
import BetterRailUI
import SwiftUI

/// `train-info-prompt-screen.tsx`: asks once whether route cards should show the platform and train number. The
/// current choice is preselected; closing the sheet keeps it.
struct TrainInfoPromptSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        TrainInfoPromptContent(
            showTrainInfo: environment.settings.settings.showRouteCardHeader, onSelect: select, onDone: { dismiss() }
        )
        .onAppear { environment.telemetry.track("train_info_prompt_shown") }
        // Done or a swipe: the final choice, including a preselected default the rider accepted without a tap
        .onDisappear {
            environment.telemetry.track(
                "train_info_prompt_completed",
                ["show_train_info": environment.settings.settings.showRouteCardHeader])
        }
    }

    private func select(_ value: Bool) {
        environment.telemetry.track(
            value ? "route_card_header_enabled" : "route_card_header_disabled", ["source": "prompt"])
        try? environment.settings.update { $0.showRouteCardHeader = value }
    }
}

struct TrainInfoPromptContent: View {
    let showTrainInfo: Bool
    let onSelect: (Bool) -> Void
    let onDone: () -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle(text: Localized.string("routes.trainInfoPromptTitle"))
                .padding(.bottom, Spacing[2])
            Text(Localized.string("routes.trainInfoPromptDescription"))
                .font(.heebo(14))
                .foregroundStyle(theme.colors.text)
                .opacity(0.8)
                .padding(.bottom, Spacing[4])

            option(Localized.string("routes.trainInfoPromptDefault"), showsTrainInfo: false)
            option(Localized.string("routes.trainInfoPromptShow"), showsTrainInfo: true)

            Button(Localized.string("common.done"), action: onDone)
                .buttonStyle(.themedGlass())
                .padding(.top, Spacing[2])

            Text(Localized.string("routes.trainInfoPromptFootnote"))
                .font(.heebo(15))
                .foregroundStyle(theme.colors.label)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, Spacing[3])
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .padding(.top, Spacing[5])
        .padding(.horizontal, Spacing[4])
    }

    private func option(_ label: String, showsTrainInfo: Bool) -> some View {
        let isSelected = showTrainInfo == showsTrainInfo
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            onSelect(showsTrainInfo)
        } label: {
            VStack(alignment: .leading, spacing: Spacing[2]) {
                Text(label)
                    .font(.heebo(16, weight: isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? theme.colors.accentText : theme.colors.text)
                // Display only: the whole option is the button
                RouteCard(route: Self.previewRoute, showTrainInfo: showsTrainInfo)
                    .allowsHitTesting(false)
            }
            .padding(Spacing[3])
            .overlay { shape.strokeBorder(isSelected ? theme.colors.primary : theme.colors.separator, lineWidth: 2) }
            .contentShape(shape)
        }
        .buttonStyle(.unstyled)
        .padding(.bottom, Spacing[3])
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// `RouteCardPreview`: a direct 26-minute train leaving now, from platform 3
    private static var previewRoute: RouteItem {
        let now = Date.now
        let arrival = now.addingTimeInterval(26 * 60)
        let train = Train(
            trainNumber: 364, originStationId: 1, destinationStationId: 2, departureTime: now, departureTimeString: "",
            arrivalTime: arrival, arrivalTimeString: "", originPlatform: 3, destinationPlatform: 2)
        return RouteItem(
            departureTime: now, departureTimeString: "", arrivalTime: arrival, arrivalTimeString: "", trains: [train])
    }
}

#if DEBUG
#Preview("Train info prompt") {
    @Previewable @State var show = false
    TrainInfoPromptContent(showTrainInfo: show, onSelect: { show = $0 }, onDone: {})
        .appLanguage(.hebrew)
}
#endif

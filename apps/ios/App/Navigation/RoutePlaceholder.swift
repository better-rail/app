import BetterRailKit
import BetterRailUI
import SwiftUI

// TODO(phase 4): the real screens replace these.

/// The planner (`(main)/index`): the root screen, with links to every route for checking the navigation.
struct PlannerPlaceholder: View {
    @Environment(Router.self) private var router
    @Environment(\.appTheme) private var theme

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Localized.string("plan.title"))
                        .font(theme.headingFont(size: 28))
                        .foregroundStyle(theme.colors.accentText)
                    Text(verbatim: "index · \(theme.accent.rawValue)").font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("route.index")
                Button(Localized.string("plan.find")) { router.open(.settings(.uiSettings)) }
                    .buttonStyle(.themedGlass())
                    .listRowBackground(Color.clear)
            }
            Section("Routes") {
                ForEach(Self.samples, id: \.self) { route in
                    Button(route.path) { router.open(route) }
                }
            }
        }
    }

    private static let samples: [Route] = [
        .routeList(RouteListParams(originId: "3700", destinationId: "680", time: .now)),
        .routeDetails,
        .selectStation(SelectStationParams(selectionType: "origin")),
        .stationHours(stationId: "3700"),
        .filter,
        .fares(originId: "3700", destinationId: "680"),
        .trainInfoPrompt,
        .livePermissions,
        .recurringRide(RecurringRideParams()),
        .settings(nil),
        .activeRide,
        .trainInfo,
        .announcements,
        .urgentAnnouncements,
        .voucher(.order),
        .liveAnnouncement(nil),
        .widgetOnboarding(step: nil),
        .paywall,
    ]
}

/// Any other route: its path and params, and the screens its flow pushes.
struct RoutePlaceholder: View {
    let route: Route
    @Environment(Router.self) private var router
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        switch route {
        case .routeList(let params): RouteListScreen(params: params)
        case .filter: FilterSheet()
        case .fares(let originId, let destinationId): FaresSheet(originId: originId, destinationId: destinationId)
        case .trainInfoPrompt: TrainInfoPromptSheet()
        case .routeDetails: RouteDetailsScreen(kind: .routeDetails)
        case .activeRide: ActiveRideScreen()
        case .trainInfo: TrainInfoScreen()
        default: placeholder
        }
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(route.path)
                .font(.title2.monospaced().bold())
                .accessibilityIdentifier("route.\(route.path)")
            Text(String(describing: route))
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            ForEach(route.next, id: \.self) { next in
                Button(next.path) { router.open(next) }
            }
            // Enough of the two settings screens to check the theme and the language switch
            if route == .settings(.language) {
                ForEach(AppLanguage.allCases, id: \.self) { language in
                    Button(language.rawValue) { try? environment.settings.setLanguage(language) }
                        .accessibilityIdentifier("language.\(language.rawValue)")
                }
            }
            if route == .settings(.uiSettings) {
                ForEach(AccentTheme.allCases, id: \.self) { accent in
                    Button(accent.rawValue) { try? environment.settings.update { $0.accentTheme = accent } }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: route.presentation == .formSheet ? nil : .infinity, alignment: .topLeading)
        .padding()
    }
}

extension Route {
    /// The screens this one leads to inside its flow
    fileprivate var next: [Route] {
        switch self {
        case .settings(nil): AppScreen.Settings.allCases.map { .settings($0) }
        case .announcements: [.urgentAnnouncements]
        case .voucher(.order): [.voucher(.code(phone: nil))]
        case .voucher(.code(let phone)): [.voucher(.passengers(phone: phone))]
        case .voucher(.passengers): [.voucher(.ticket(code: nil))]
        case .liveAnnouncement(nil): AppScreen.LiveAnnouncement.allCases.map { .liveAnnouncement($0) }
        case .widgetOnboarding(let step): (step ?? 0) < 3 ? [.widgetOnboarding(step: (step ?? 0) + 1)] : []
        case .activeRide: [.trainInfo]
        default: []
        }
    }
}

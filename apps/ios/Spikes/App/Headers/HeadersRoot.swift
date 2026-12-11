import BetterRailKit
import SwiftUI

enum MockScreen: String {
    /// `settings` and `uiSettings` present the settings sheet over the planner; `filter` the form sheet over the list
    case planner, routeList, routeDetails, settings, uiSettings, filter
}

/// A: RN's legacy header (`enableLegacyHeaderAppearance`): an opaque bar in the navigation theme's card color.
/// B: the iOS 26 default: a transparent bar with glass items and the soft scroll-edge effect.
enum HeaderStyle {
    case opaque, glass
}

enum MockRoute: Hashable {
    case routeList, routeDetails
}

/// The mock-ups' fixed data: Tel Aviv Savidor → Jerusalem Yitzhak Navon.
enum MockData {
    static let originId = 3700
    static let destinationId = 680
    static let stopIds = [4600, 4900, 8600]
    /// The train's stops before the origin, shown greyed as RN's "show full route"
    static let earlierStopIds = [2800, 3100, 3300, 3500, 3600]
    static let stations: Stations = (try? Stations.bundled.get()) ?? Stations([])

    static func name(_ id: Int, _ language: AppLanguage) -> String { stations.name(of: id, in: language) ?? "—" }
    static func shortName(_ id: Int, _ language: AppLanguage) -> String {
        stations[id]?.shortName(in: language) ?? name(id, language)
    }

    /// Departures every 30 minutes from 14:05 Israel time today; 38 minutes, direct.
    static let routes: [(train: Int, platform: Int, departure: Date, arrival: Date)] = (0..<14).map { index in
        let start = IsraelTime.calendar.date(bySettingHour: 14, minute: 5, second: 0, of: .now) ?? .now
        let departure = start.addingTimeInterval(Double(index) * 30 * 60)
        return (train: 517 + index * 2, platform: index.isMultiple(of: 2) ? 3 : 4, departure, departure.addingTimeInterval(38 * 60))
    }
}

struct HeadersRoot: View {
    @State private var path = Self.initialPath

    private static var initialPath: [MockRoute] {
        switch SpikeConfig.screen {
        case .planner, .settings, .uiSettings: []
        case .routeList, .filter: [.routeList]
        case .routeDetails: [.routeList, .routeDetails]
        }
    }

    var body: some View {
        let style = SpikeConfig.headerStyle
        let language = AppLanguage.launched
        Themed { palette in
            NavigationStack(path: $path) {
                // Under the settings sheet the planner keeps B, the style picked for it
                PlannerMock(style: [.settings, .uiSettings].contains(SpikeConfig.screen) ? .glass : style, language: language)
                    .navigationDestination(for: MockRoute.self) { route in
                        switch route {
                        case .routeList: RouteListMock(style: style, language: language, scrolled: SpikeConfig.scrolled)
                        case .routeDetails:
                            RouteDetailsMock(style: style, language: language, scrolled: SpikeConfig.scrolled)
                        }
                    }
            }
            .tint(palette.accent)
        }
        .environment(\.themeId, SpikeConfig.themeId)
        .environment(\.layoutDirection, language.layoutDirection)
        .preferredColorScheme(SpikeConfig.colorScheme)
    }
}

extension View {
    /// Applies header style A or B to a pushed screen's navigation bar.
    @ViewBuilder
    func mockHeader(_ style: HeaderStyle, palette: Palette) -> some View {
        switch style {
        case .opaque:
            toolbarBackground(palette.headerBackground, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
        case .glass:
            toolbarBackground(.automatic, for: .navigationBar)
        }
    }
}

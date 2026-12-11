#if DEBUG
import BetterRailKit
import BetterRailUI
import SwiftUI

/// The shared screen pieces on the simulator, for comparing with RN by eye. Launch with
/// `-SharedGallery routeList|settings|photos`, optionally with `-SharedGalleryTheme telAviv` and
/// `-SharedGalleryScheme dark`.
struct SharedGallery: View {
    enum Page: String {
        case routeList, settings, photos
    }

    private enum Pushed: Hashable {
        case routeList, uiSettings
    }

    static var page: Page? { UserDefaults.standard.string(forKey: "SharedGallery").flatMap(Page.init) }

    let page: Page
    @State private var path: [Pushed] = []

    private static func argument(_ name: String) -> String { UserDefaults.standard.string(forKey: name) ?? "" }
    private let accent = AccentTheme(rawValue: argument("SharedGalleryTheme")) ?? .default
    private let scheme = ColorSchemePreference(rawValue: argument("SharedGalleryScheme")) ?? .automatic

    var body: some View {
        NavigationStack(path: $path) {
            root
                .navigationDestination(for: Pushed.self) { pushed in
                    switch pushed {
                    case .routeList: RouteListMock()
                    case .uiSettings:
                        SettingsPageMock().legacyOpaqueNavigationBar(title: Localized.string("settings.uiSettings"))
                    }
                }
        }
        .headerTint()
        .onAppear {
            path = switch page {
            case .routeList: [.routeList]
            case .settings: [.uiSettings]
            case .photos: []
            }
        }
        .appLanguage(AppLanguage.launched)
        .appTheme(accent, colorScheme: scheme)
    }

    @ViewBuilder private var root: some View {
        switch page {
        case .routeList: Text(verbatim: "Planner")
        case .settings:
            SettingsPageMock()
                .legacyOpaqueNavigationBar(title: Localized.string("settings.title"))
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(Localized.string("common.close"), systemImage: "xmark") {}
                    }
                }
        case .photos: PhotosMock()
        }
    }
}

private struct RouteListMock: View {
    @Environment(\.appTheme) private var theme
    @State private var swapped = false

    var body: some View {
        VStack(spacing: 0) {
            StationHeader(
                originId: swapped ? RouteFixtures.destinationId : RouteFixtures.originId,
                destinationId: swapped ? RouteFixtures.originId : RouteFixtures.destinationId,
                isEditable: true, onSwap: { swapped.toggle() })
            ScrollView {
                VStack(spacing: Spacing[3]) {
                    ForEach(RouteFixtures.cards) { card in
                        Button {} label: { card.view }.buttonStyle(.unstyled)
                    }
                }
                .padding(.horizontal, Spacing[3])
                .padding(.vertical, Spacing[4])
            }
        }
        .background(theme.colors.background)
        .transparentOverPhotoBar()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(Localized.string("favorites.title"), systemImage: "star") {}
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Menu(Localized.string("routes.routeActions"), systemImage: "ellipsis") {
                    Button(Localized.string("fares.title"), systemImage: "shekelsign") {}
                }
            }
        }
    }
}

private struct SettingsPageMock: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing[3]) {
                ForEach(RouteFixtures.cards.prefix(3)) { $0.view }
                Toggle(isOn: .constant(true)) { Text(Localized.string("settings.showRouteCardHeader")) }
                    .padding(Spacing[3])
                    .background(theme.colors.secondaryBackground, in: .rect(cornerRadius: 16))
            }
            .padding(Spacing[4])
        }
        .background(theme.colors.background)
    }
}

private struct PhotosMock: View {
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 175), spacing: Spacing[3])], spacing: Spacing[3]) {
                // An unknown id shows the no-photo placeholder
                ForEach(["0"] + ((try? Stations.bundled.get())?.all.map(\.id) ?? []), id: \.self) { id in
                    StationPhoto(stationId: id)
                        .frame(height: 125)
                        .clipShape(.rect(cornerRadius: 10, style: .continuous))
                }
            }
            .padding(Spacing[3])
        }
    }
}
#endif

import BetterRailKit
import BetterRailUI
import SwiftUI

/// `select-station-screen.tsx`'s content: the search bar over the station cards that match. Without results (nothing
/// typed, or no match) it shows the recent searches and, from the second recent search, the favorite routes.
struct SelectStationContent: View {
    @Binding var searchTerm: String
    let results: [Station]
    /// The change-station picker: a fixed list, no search, recents or favorites
    var isChangeStation = false
    var recents: [Station] = []
    var favorites: [FavoriteRoute] = []
    var showsFavorites = false
    /// The "Background Pattern" setting
    var showsThemeBackground = false
    var autoFocus = false
    var showsTrainStartInfo = false
    var replacingStationId: String?
    var badges: (Station) -> [StationCard.Badge] = { _ in [] }
    var isSelected: (Station) -> Bool = { _ in false }
    var onCancel: () -> Void = {}
    var onTrainStartInfo: () -> Void = {}
    var onPickStation: (Station) -> Void = { _ in }
    var onPickRecent: (Station) -> Void = { _ in }
    var onHideRecent: (Station) -> Void = { _ in }
    var onPickFavorite: (FavoriteRoute) -> Void = { _ in }
    var onRenameFavorite: (FavoriteRoute, String) -> Void = { _, _ in }
    var onRemoveFavorite: (FavoriteRoute) -> Void = { _ in }
    var onReorderFavorites: ([String]) -> Void = { _ in }

    @Environment(\.appTheme) private var theme
    @State private var position = ScrollPosition(edge: .top)

    var body: some View {
        VStack(spacing: 0) {
            StationSearchBar(
                searchTerm: $searchTerm, showsSearch: !isChangeStation, autoFocus: autoFocus,
                showsTrainStartInfo: showsTrainStartInfo, onCancel: onCancel, onTrainStartInfo: onTrainStartInfo)

            ScrollView {
                LazyVStack(spacing: 0) {
                    if results.isEmpty {
                        if !isChangeStation { suggestions.transition(.opacity) }
                    } else {
                        ForEach(results) { station in
                            stationButton(station)
                                .padding(.horizontal, Spacing[3])
                                .padding(.bottom, Spacing[3])
                                .transition(.opacity)
                        }
                    }
                }
                .padding(.top, Spacing[3])
                .animation(.smooth(duration: 0.4), value: results.map(\.id))
            }
            .scrollPosition($position)
            .scrollDismissesKeyboard(.never)
            // RN's keyboard-avoiding screen ends the list at the keyboard, which stays opaque
            .mask { Rectangle().ignoresSafeArea(.container, edges: .bottom) }
            .background {
                ThemeBackground(isVisible: showsThemeBackground, fade: .uniform, surface: .secondaryBackground)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
        .background(theme.colors.secondaryBackground)
        .onChange(of: searchTerm) { position.scrollTo(edge: .top) }
    }

    private var suggestions: some View {
        VStack(spacing: 0) {
            RecentSearchesBox(stations: recents, onPick: onPickRecent, onHide: onHideRecent)
            if showsFavorites {
                FavoriteRoutesSection(
                    routes: favorites, onPick: onPickFavorite, onRename: onRenameFavorite, onRemove: onRemoveFavorite,
                    onReorder: onReorderFavorites)
            }
        }
    }

    private func stationButton(_ station: Station) -> some View {
        let selected = isSelected(station)
        return Button {
            onPickStation(station)
        } label: {
            StationCard(
                station: station, badges: badges(station), isSelected: selected,
                isLoading: station.id == replacingStationId)
        }
        .buttonStyle(ScaleButtonStyle())
        .disabled(replacingStationId != nil)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("station-item-\(station.id)")
    }
}

#Preview("Select station") {
    @Previewable @State var term = ""
    let stations = try! Stations.bundled.get()
    SelectStationContent(
        searchTerm: $term,
        results: StationSearch.bundled.search(term),
        recents: ["3700", "680", "2300"].compactMap { stations[$0] },
        favorites: [FavoriteRoute(originId: "3700", destinationId: "680", label: "Work")],
        showsFavorites: true
    )
    .measuresScreenHeight()
    .appLanguage(.english)
}

#Preview("Change station") {
    let stations = try! Stations.bundled.get()
    SelectStationContent(
        searchTerm: .constant(""),
        results: ["4600", "3700", "2300"].compactMap { stations[$0] },
        isChangeStation: true,
        showsTrainStartInfo: true,
        badges: { $0.id == "2300" ? [.init(label: "Train starts here", systemImage: "star.fill", highlight: true)] : [] },
        isSelected: { $0.id == "4600" }
    )
    .measuresScreenHeight()
    .appLanguage(.english)
}

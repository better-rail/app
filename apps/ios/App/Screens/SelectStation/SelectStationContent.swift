import BetterRailKit
import BetterRailUI
import SwiftUI

/// `select-station-screen.tsx`'s content: the station cards that match the search field. Without results (nothing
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
    @Environment(\.isInCard) private var isInCard
    @Environment(\.stationPickerMargin) private var margin
    @State private var position = ScrollPosition(edge: .top)

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if results.isEmpty {
                    if !isChangeStation { suggestions.transition(.opacity) }
                } else {
                    ForEach(results) { station in
                        stationButton(station)
                            .padding(.horizontal, margin)
                            .padding(.bottom, Spacing[3])
                            .transition(.opacity)
                    }
                }
            }
            // Clear of the card's rounded corners; the change-station picker has the navigation bar there
            .padding(.top, isInCard && !isChangeStation ? Spacing[5] : Spacing[3])
            .animation(.smooth(duration: 0.4), value: results.map(\.id))
        }
        .scrollPosition($position)
        .scrollDismissesKeyboard(.never)
        // RN's keyboard-avoiding screen ends the list at the keyboard, which stays opaque
        .mask { Rectangle().ignoresSafeArea(.container) }
        .background {
            ThemeBackground(isVisible: showsThemeBackground, fade: .uniform, surface: .secondaryBackground)
                .ignoresSafeArea()
        }
        .background(theme.colors.secondaryBackground)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(
            StationSearchField(
                searchTerm: $searchTerm, isEnabled: !isChangeStation, onCancel: onCancel))
        .toolbar {
            if showsTrainStartInfo {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: onTrainStartInfo) {
                        Image(systemName: "info.circle")
                    }
                    .accessibilityLabel(Localized.string("routeDetails.trainStartsHereInfoTitle"))
                    .accessibilityIdentifier("train-start-info-button")
                }
            }
        }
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

/// `search-input.tsx` with its Cancel, as a glass search bar at the bottom where it rises with the keyboard (iOS 26's
/// search placement). Not in the change-station picker, which keeps the navigation bar's close button.
private struct StationSearchField: ViewModifier {
    @Binding var searchTerm: String
    let isEnabled: Bool
    let onCancel: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.stationPickerMargin) private var margin
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaBar(edge: .bottom) { bar }
                .onAppear {
                    // A plain field takes focus during the cover's slide, so the keyboard rises with it;
                    // `.searchable` only activates after the slide ends, then pauses before the keyboard
                    isFocused = true
                }
        } else {
            content
        }
    }

    /// Capped like the bar's text, or the buttons outgrow their labels at accessibility sizes
    private var height: CGFloat { 48 * Typography.fontScale(min(dynamicTypeSize, Typography.maxDynamicTypeSize)) }

    private var bar: some View {
        HStack(spacing: Spacing[2]) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField(Localized.string("selectStation.placeholder"), text: $searchTerm)
                    .focused($isFocused)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .accessibilityIdentifier("station-search-input")
                if !searchTerm.isEmpty {
                    Button {
                        searchTerm = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(NativeStrings.string("selectStation.clearSearch"))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: height)
            .contentShape(.capsule)
            .onTapGesture { isFocused = true }
            .glassEffect(.regular.interactive(), in: .capsule)

            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.body.weight(.medium))
                    .frame(width: height, height: height)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(Localized.string("common.cancel"))
            .accessibilityIdentifier("cancel-station-selection")
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .padding(.horizontal, margin)
        .padding(.bottom, Spacing[2])
    }
}

extension EnvironmentValues {
    /// Drawn in the map layout's card, over the screen that opened it
    @Entry var isInCard = false

    /// The picker's side margin: in the card, the planner's, which it opens over
    var stationPickerMargin: CGFloat { isInCard ? Spacing[4] : Spacing[3] }
}

#Preview("Select station") {
    @Previewable @State var term = ""
    let stations = try! Stations.current.get()
    NavigationStack {
        SelectStationContent(
            searchTerm: $term,
            results: StationSearch.current.search(term),
            recents: ["3700", "680", "2300"].compactMap { stations[$0] },
            favorites: [FavoriteRoute(originId: "3700", destinationId: "680", label: "Work")],
            showsFavorites: true
        )
    }
    .measuresScreenHeight()
    .appLanguage(.english)
}

#Preview("Change station") {
    let stations = try! Stations.current.get()
    NavigationStack {
        SelectStationContent(
            searchTerm: .constant(""),
            results: ["4600", "3700", "2300"].compactMap { stations[$0] },
            isChangeStation: true,
            showsTrainStartInfo: true,
            badges: {
                $0.id == "2300" ? [.init(label: "Train starts here", systemImage: "star.fill", highlight: true)] : []
            },
            isSelected: { $0.id == "4600" }
        )
    }
    .measuresScreenHeight()
    .appLanguage(.english)
}

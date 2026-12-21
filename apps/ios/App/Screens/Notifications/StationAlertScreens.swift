import BetterRailKit
import BetterRailUI
import SwiftUI

/// `notifications-select-stations-screen.tsx`: every station, searchable, each toggling whether it is followed (on
/// every line; its card narrows that). RN draws its own search row with "Done (n)" beside it; here the search field is
/// the bar's and Done sits in the bar.
struct NotificationsSelectStationsScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appLanguage) private var language
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var searchTerm = ""
    @State private var showsDenied = false
    @State private var showsLimit = false
    @State private var taps = 0

    var body: some View {
        let followed = Set(environment.settings.settings.stationAlerts.map(\.stationId))
        ScrollView {
            LazyVStack(spacing: Spacing[3]) {
                ForEach(stations) { station in
                    StationListItem(
                        stationId: station.id, title: station.name(in: language),
                        isSelected: followed.contains(station.id), identifier: "station-alert-option-\(station.id)"
                    ) { toggle(station.id, isFollowed: followed.contains(station.id)) }
                }
            }
            .padding(.horizontal, Spacing[4])
            .padding(.vertical, Spacing[3])
        }
        .scrollDismissesKeyboard(.immediately)
        .background(theme.colors.background)
        .searchable(text: $searchTerm, placement: .navigationBarDrawer(displayMode: .always))
        .statusNavigationBar(title: Localized.string("stationAlerts.selectStations"))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    dismiss()
                } label: {
                    Text(verbatim: "\(Localized.string("common.done")) (\(followed.count))")
                }
                .accessibilityIdentifier("station-alerts-done")
            }
        }
        .haptic(.impactLight, trigger: taps)
        .notificationsDeniedAlert(isPresented: $showsDenied, title: Localized.string("stationAlerts.settingsTitle"))
        .stationLimitAlert(isPresented: $showsLimit)
    }

    /// Every station by name, or the ones the search finds
    private var stations: [Station] {
        let term = searchTerm.trimmingCharacters(in: .whitespaces)
        if !term.isEmpty { return StationSearch.current.search(term) }
        return environment.stations.all.sorted {
            $0.name(in: language).compare($1.name(in: language), locale: language.locale) == .orderedAscending
        }
    }

    private func toggle(_ stationId: String, isFollowed: Bool) {
        taps += 1
        if isFollowed {
            environment.unfollowStation(stationId, source: "select_stations")
            return
        }
        // Asked before the first station is added, as the station card does
        Task {
            switch await environment.followStation(
                stationId, source: "select_stations", permissionSource: "select_stations")
            {
            case .followed: break
            case .notificationsOff: showsDenied = true
            case .full: showsLimit = true
            }
        }
    }
}

/// `station-alert-edit-screen.tsx`: one station's notifications, from the settings: the switch, which of its lines
/// and which days count, and a way on to its card.
struct StationAlertEditScreen: View {
    let stationId: String

    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appLanguage) private var language
    @Environment(\.appTheme) private var theme
    @State private var taps = 0

    var body: some View {
        // RN draws nothing for a station it doesn't know
        if let station = environment.stations[stationId] {
            let name = station.name(in: language)
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing[4]) {
                    HStack(spacing: Spacing[3]) {
                        StationPhoto(stationId: stationId)
                            .frame(width: 52, height: 52)
                            .clipShape(.circle)
                        Text(name)
                            .font(.heebo(22, weight: .bold))
                            .foregroundStyle(theme.colors.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityAddTraits(.isHeader)
                    }
                    StationAlertsCard(stationId: stationId, source: "settings")
                    Button(action: openCard) {
                        Text(Localized.string("stationAlerts.openStationCard"))
                            .font(.heebo(16, weight: .semibold))
                            .foregroundStyle(theme.colors.link)
                            .padding(.vertical, Spacing[2])
                            .contentShape(.rect)
                    }
                    .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
                    .accessibilityAddTraits(.isLink)
                    .accessibilityIdentifier("station-alert-open-card")
                }
                .padding(.horizontal, Spacing[4])
                .padding(.top, Spacing[4])
                .padding(.bottom, Spacing[5])
            }
            .scrollIndicators(.hidden)
            .background(theme.colors.background)
            .statusNavigationBar(title: name)
            .haptic(.impactLight, trigger: taps)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("station-alert-edit")
        }
    }

    /// `openStationAlert`: the station's card, over the service status list
    private func openCard() {
        taps += 1
        environment.telemetry.track("station_alert_opened", ["stationId": stationId])
        router.open(.serviceStation(stationId: stationId))
    }
}

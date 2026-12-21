import BetterRailKit
import BetterRailUI
import MapKit
import SwiftUI

// The phone's screens around the panels (`app/service-status/_layout.tsx`): the list in a modal with its close button
// (the modal host's), a line pushed inside it, and a station's card on a sheet over it.

/// `service-status-screen.tsx`: how every line is running, and when it was last fetched. The bell in the bar opens
/// the station alerts page.
struct ServiceStatusScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appTheme) private var theme
    @State private var updatedAt: Date?

    var body: some View {
        ScrollView {
            ServiceStatusPanel(density: .full) { router.open(.serviceLine(lineId: $0)) }
                .padding(.horizontal, Spacing[4])
                .padding(.top, Spacing[3])
                .padding(.bottom, Spacing[5])
        }
        .safeAreaInset(edge: .bottom) {
            if let updatedAt { LastUpdatedLabel(date: updatedAt) }
        }
        .background(theme.colors.background)
        .statusNavigationBar(title: Localized.string("serviceStatus.title"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    environment.telemetry.track("station_alerts_settings_pressed", ["source": "service_status"])
                    router.open(.settings(.notifications))
                } label: {
                    Image(systemName: "bell").foregroundStyle(Color.primary)
                }
                .accessibilityLabel(Localized.string("stationAlerts.settingsTitle"))
                .accessibilityIdentifier("service-status-station-alerts")
            }
        }
        .task {
            for await state in await environment.observeServiceStatus() {
                updatedAt = state.data == nil ? nil : state.dataUpdatedAt
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("service-status-screen")
    }
}

/// `line-screen.tsx`: a line's page, pushed inside the service status modal. A station on it opens the station's card.
struct LineScreen: View {
    let lineId: String

    @Environment(Router.self) private var router
    @Environment(\.appTheme) private var theme

    var body: some View {
        ScrollView {
            LinePanel(lineId: lineId, density: .full) { router.open(.serviceStation(stationId: $0)) }
                .padding(Spacing[4])
                .padding(.bottom, Spacing[2])
        }
        .background(theme.colors.background)
        .statusNavigationBar(title: Localized.string("serviceStatus.lineDetails"))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("line-status-screen")
    }
}

/// `station-screen.tsx` on RN's `stationSheetOptions`: a station's card on a sheet that opens at 70% of the screen and
/// grows to all of it, like a place card in Apple Maps. Directions, the bell and the close button are the sheet's
/// toolbar items over the photo; the bell and the header's pills take the card to their sections.
struct StationScreen: View {
    let stationId: String

    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language
    /// The card is scrolled no further than its photo, which then lies under the bar
    @State private var isAtPhoto = true

    var body: some View {
        let isFollowed = environment.settings.settings.stationAlerts.isFollowing(stationId)
        let station = (try? Stations.current.get())?[stationId]
        // Over the photo the bar goes dark, with white buttons, and leaves the photo unblurred
        let photoUnderBar = isAtPhoto && StationPhotos.uiImage(for: stationId) != nil
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    StationPanel(stationId: stationId, density: .full) { router.open(.serviceLine(lineId: $0)) }
                        .padding(.bottom, Spacing[5])
                        .environment(\.showStationSection) { section in
                            withAnimation { proxy.scrollTo(section.scrollID, anchor: .top) }
                        }
                }
                .scrollIndicators(.hidden)
                // The photo runs to the sheet's top edge, under its grabber and toolbar
                .ignoresSafeArea(.container, edges: .top)
                // The photo is at least 180pt tall; the bar covers its top 60 or so
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 120 } action: {
                    isAtPhoto = $1
                }
                .scrollEdgeEffectHidden(photoUnderBar, for: .top)
                .toolbar {
                    if let station {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { openDirections(to: station) } label: {
                                Image(systemName: "arrow.triangle.turn.up.right.diamond")
                            }
                            .tint(Color.primary)
                            .accessibilityLabel(NativeStrings.string("station.directions"))
                            .accessibilityIdentifier("station-directions")
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            withAnimation { proxy.scrollTo(StationSection.alerts.scrollID, anchor: .top) }
                        } label: {
                            Image(systemName: isFollowed ? "bell.fill" : "bell")
                        }
                        // Label-coloured like the other sheets' close button, not the app's blue
                        .tint(Color.primary)
                        .accessibilityLabel(Localized.string("stationAlerts.cardTitle"))
                        .accessibilityAddTraits(isFollowed ? [.isSelected] : [])
                        .accessibilityIdentifier(isFollowed ? "station-bell-on" : "station-bell-off")
                    }
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .close) { dismiss() }
                            .tint(Color.primary)
                            .accessibilityIdentifier("station-close")
                    }
                }
                .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
                .toolbarColorScheme(photoUnderBar ? .dark : nil, for: .navigationBar)
                .navigationBarTitleDisplayMode(.inline)
            }
            .background(theme.colors.background)
        }
        .presentationDetents([.fraction(0.7), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(theme.colors.background.color)
    }

    /// Apple Maps' directions to the station, from wherever the rider is
    private func openDirections(to station: Station) {
        let item = MKMapItem(location: CLLocation(latitude: station.lat, longitude: station.lon), address: nil)
        item.name = station.name(in: language)
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
    }
}

extension View {
    /// The service status stack's bar: the title in the heading font and the text colour, over the page's grey
    func statusNavigationBar(title: String) -> some View {
        modifier(StatusNavigationBar(title: title))
    }
}

/// "Last updated 5 minutes ago", ticking over every half minute
private struct LastUpdatedLabel: View {
    let date: Date
    @Environment(\.appTheme) private var theme

    var body: some View {
        TimelineView(.periodic(from: date, by: 30)) { context in
            Text(text(now: context.date))
                .font(.heebo(13))
                .foregroundStyle(theme.colors.label)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing[2])
        }
        .accessibilityIdentifier("service-status-updated")
    }

    private func text(now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        guard minutes > 0 else { return NativeStrings.string("serviceStatus.updatedJustNow") }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Localized.locale
        formatter.unitsStyle = .full
        return NativeStrings.string("serviceStatus.lastUpdated", formatter.localizedString(fromTimeInterval: -Double(minutes * 60)))
    }
}

private struct StatusNavigationBar: ViewModifier {
    let title: String
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
            // The system blue for the page's own controls; the stack's tint is the bar's
            .tint(Color.blue)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title)
                        .font(theme.headingFont(size: 19, weight: .regular))
                        .foregroundStyle(theme.colors.text)
                        .lineLimit(1)
                }
            }
    }
}

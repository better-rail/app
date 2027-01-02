import BetterRailKit
import BetterRailUI
import MapKit
import SwiftUI

// The phone's screens around the panels (`app/service-status/_layout.tsx`): the list in a modal with its close button
// (the modal host's), a line pushed inside it, and a station's card on a sheet over it.

/// `service-status-screen.tsx`: how every line is running, over the map of the rider's lines. The bell in the bar opens the station alerts hub and
/// reflects whether alerts are active or paused.
struct ServiceStatusScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appTheme) private var theme
    @State private var permission: NotificationPermission?

    var body: some View {
        let followedCount = environment.settings.settings.stationAlerts.filter { environment.stations[$0.stationId] != nil }.count
        let isPaused = followedCount > 0 && permission != nil && permission != .granted
        let isActive = followedCount > 0 && !isPaused

        ScrollView {
            ServiceStatusPanel(
                density: .full,
                openLine: { router.open(.serviceLine(lineId: $0)) },
                openUpdate: { router.open(.serviceUpdate(id: $0)) }
            )
                .padding(.horizontal, Spacing[4])
                .padding(.top, Spacing[3])
                .padding(.bottom, Spacing[5])
        }
        .statusPageBackground()
        .statusNavigationBar(title: Localized.string("serviceStatus.title"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    environment.telemetry.track("station_alerts_settings_pressed", ["source": "service_status"])
                    router.open(.settings(.notifications))
                } label: {
                    Image(systemName: isPaused ? "bell.slash.fill" : isActive ? "bell.fill" : "bell")
                        .foregroundStyle(
                            isPaused ? theme.colors.error.color : isActive ? theme.colors.primary.color : Color.primary
                        )
                }
                .accessibilityLabel(bellAccessibilityLabel(count: followedCount, paused: isPaused))
                .accessibilityIdentifier("service-status-station-alerts")
            }
        }
        .readsNotificationPermission(into: $permission)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("service-status-screen")
    }

    private func bellAccessibilityLabel(count: Int, paused: Bool) -> String {
        let title = Localized.string("stationAlerts.settingsTitle")
        if paused { return "\(title), \(NativeStrings.string("stationAlerts.statusPaused"))" }
        if count > 0 { return "\(title), \(NativeStrings.plural("stationAlerts.stationCount", count))" }
        return title
    }
}

/// `line-screen.tsx`: a line's page, pushed inside the service status modal. A station on it opens the station's card.
struct LineScreen: View {
    let lineId: String

    @Environment(Router.self) private var router
    @Environment(\.appLanguage) private var language

    var body: some View {
        ScrollView {
            LinePanel(
                lineId: lineId, density: .full,
                openStation: { router.open(.serviceStation(stationId: $0)) },
                openTrain: { router.open(.serviceLineTrain(lineId: lineId, trainNumber: $0)) }
            )
            .padding(.horizontal, Spacing[4])
            .padding(.top, Spacing[3])
            .padding(.bottom, Spacing[5])
        }
        .statusPageBackground()
        // A line that isn't in the catalogue has its name on a band in the page
        .statusNavigationBar(title: RailLines.lineInForce(lineId)?.name(in: language) ?? "")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("line-status-screen")
    }
}

/// A change Israel Railways announced: a page of its own, pushed like a line's.
struct ServiceUpdateScreen: View {
    let updateId: String

    @Environment(Router.self) private var router

    var body: some View {
        ScrollView {
            ServiceUpdatePanel(updateId: updateId) { router.open(.serviceLine(lineId: $0)) }
                .padding(.horizontal, Spacing[4])
                .padding(.top, Spacing[3])
                .padding(.bottom, Spacing[5])
        }
        .statusPageBackground()
        .statusNavigationBar(title: Localized.string("serviceStatus.updates.tab"))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("service-update-screen")
    }
}

/// `station-screen.tsx` on RN's `stationSheetOptions`: a station's card on a sheet that opens at 70% of the screen and
/// grows to all of it, like a place card in Apple Maps; over the status map, at half of it, with the map on the station
/// above and still there to move. Directions, the bell and the close button are the sheet's
/// toolbar items over the photo; the bell and the header's pills take the card to their sections.
struct StationScreen: View {
    let stationId: String

    @Environment(Router.self) private var router
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isInCard) private var isInCard
    /// Where the sheet over the status map is
    @State private var detent = PresentationDetent.statusHalf

    var body: some View {
        NavigationStack {
            StationPage(stationId: stationId) {
                if isInCard { router.close(.serviceStation(stationId: stationId)) } else { dismiss() }
            }
            .background(theme.colors.background)
        }
        .environment(\.statusDetent, $detent)
        .modifier(StationSheet(detent: $detent))
    }
}

/// The stations of a route, opened from the route list and route details: the origin's card first, with a switch to the
/// destination's. It is a page of the service status's sheet, whose map goes along (`Router.routeStationId`).
struct RouteStationsScreen: View {
    let originId: String
    let destinationId: String

    @Environment(Router.self) private var router

    var body: some View {
        let stationId = router.routeStationId(on: .routeStations(originId: originId, destinationId: destinationId)) ?? originId
        StationPage(
            stationId: stationId,
            // The route list may be between a station and itself
            stationSwitch: originId == destinationId
                ? nil
                : RouteStationSwitch(
                    stationIds: [originId, destinationId],
                    selection: Binding(get: { stationId }, set: { id in
                        withAnimation(.smooth(duration: 0.25)) { router.showRouteStation(id) }
                    }))
        )
        .statusPageBackground()
        .haptic(.impactLight, trigger: stationId)
    }
}

/// A station's card, with the bar over its photo
private struct StationPage: View {
    let stationId: String
    /// Floats over the card's foot, for the stations of a route
    var stationSwitch: RouteStationSwitch?
    /// Of a card on a sheet of its own; a page has the stack's button
    var close: (() -> Void)?

    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appLanguage) private var language
    @Environment(\.statusDetent) private var detent
    /// The card is scrolled no further than its photo, which then lies under the bar
    @State private var isAtPhoto = true
    @State private var showsAlertSheet = false
    @State private var showsDenied = false
    @State private var showsLimit = false
    @State private var follows = 0
    /// From the sheet's foot to the top of the switch
    @State private var switchReach: CGFloat = 0

    var body: some View {
        let isFollowed = environment.settings.settings.stationAlerts.isFollowing(stationId)
        let station = (try? Stations.current.get())?[stationId]
        // Over the photo the bar goes dark, with white buttons, and leaves the photo unblurred
        let photoUnderBar = isAtPhoto && StationPhotos.uiImage(for: stationId) != nil
        ScrollViewReader { proxy in
            ScrollView {
                StationPanel(
                    stationId: stationId, density: .full,
                    openTrain: { router.open(.serviceLineTrain(lineId: $0, trainNumber: $1)) },
                    openLine: { router.open(.serviceLine(lineId: $0)) },
                    openUpdate: { router.open(.serviceUpdate(id: $0)) }
                )
                .padding(.bottom, Spacing[5])
                .environment(\.showStationSection) { section in
                    if let detent, detent.wrappedValue.isStatusStrip { detent.wrappedValue = .statusHalf }
                    withAnimation { proxy.scrollTo(section.scrollID, anchor: .top) }
                }
            }
            // Another station's card starts at its photo
            .id(stationId)
            .transition(.opacity)
            .scrollIndicators(.hidden)
            // The photo runs to the sheet's top edge, under its grabber and toolbar
            .ignoresSafeArea(.container, edges: .top)
            // The photo is at least 180pt tall; the bar covers its top 60 or so
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 120 } action: {
                isAtPhoto = $1
            }
            .scrollEdgeEffectHidden(photoUnderBar, for: .top)
            .modifier(StationSwitchBar(stationSwitch: stationSwitch, reach: $switchReach))
            .onChange(of: stationId) { isAtPhoto = true }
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
                        handleBellTap(isFollowed: isFollowed)
                    } label: {
                        Image(systemName: isFollowed ? "bell.fill" : "bell")
                    }
                    // Label-coloured like the other sheets' close button, not the app's blue
                    .tint(Color.primary)
                    .accessibilityLabel(
                        isFollowed
                            ? NativeStrings.string("stationAlerts.alertsOn")
                            : Localized.string("stationAlerts.toggle")
                    )
                    .accessibilityAddTraits(isFollowed ? [.isSelected] : [])
                    .accessibilityIdentifier(isFollowed ? "station-bell-on" : "station-bell-off")
                }
                if let close {
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .close, action: close)
                            .tint(Color.primary)
                            .accessibilityIdentifier("station-close")
                    }
                }
            }
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .toolbarColorScheme(photoUnderBar ? .dark : nil, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
        }
        .haptic(.impactLight, trigger: follows)
        .notificationsDeniedAlert(isPresented: $showsDenied, title: Localized.string("stationAlerts.cardTitle"))
        .stationLimitAlert(isPresented: $showsLimit)
        .sheet(isPresented: $showsAlertSheet) {
            StationAlertSheet(stationId: stationId, source: "station_bell")
                .appLanguage(language)
        }
        .environment(\.stationSheetFoot, switchReach)
    }

    /// Tapping the bell when off follows immediately (1 tap); when on, opens the alert customization sheet.
    private func handleBellTap(isFollowed: Bool) {
        if isFollowed {
            showsAlertSheet = true
            return
        }
        Task {
            switch await environment.followStation(stationId, source: "station_bell") {
            case .followed: follows += 1
            case .notificationsOff: showsDenied = true
            case .full: showsLimit = true
            }
        }
    }

    /// Apple Maps' directions to the station, from wherever the rider is
    private func openDirections(to station: Station) {
        let item = MKMapItem(location: CLLocation(latitude: station.lat, longitude: station.lon), address: nil)
        item.name = station.name(in: language)
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
    }
}

/// The route's origin and destination, as the two halves of a segmented control on glass
struct RouteStationSwitch: View {
    /// How much higher a sheet drawn down to its name is for it
    static let room: CGFloat = 66

    let stationIds: [String]
    @Binding var selection: String

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appLanguage) private var language
    @Environment(\.appTheme) private var theme

    var body: some View {
        Picker(NativeStrings.string("station.info"), selection: $selection) {
            ForEach(stationIds, id: \.self) { id in
                Text(environment.stations[id]?.shortName(in: language) ?? "").tag(id)
            }
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
        .padding(Spacing[1])
        // Glass alone lets the card's words through, among the stations' names
        .background(theme.colors.background.color.opacity(0.8), in: .capsule)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, Spacing[4])
        .padding(.bottom, Spacing[2])
        .accessibilityIdentifier("route-station-switch")
    }
}

private struct StationSwitchBar: ViewModifier {
    let stationSwitch: RouteStationSwitch?
    @Binding var reach: CGFloat
    @Environment(\.heightBelowSheet) private var heightBelowSheet

    func body(content: Content) -> some View {
        if let stationSwitch {
            content.safeAreaBar(edge: .bottom) {
                stationSwitch.onGeometryChange(for: CGFloat.self) { [heightBelowSheet] in
                    $0.size.height + $0.safeAreaInsets.bottom - heightBelowSheet
                } action: { reach = $0 }
            }
        } else {
            content
        }
    }
}

/// The station's sheet, which leaves half of the service status's map in view, or nearly all of it once it is drawn down. In the unfolded Duo's card it is no
/// sheet of its own: these would be taken for that card's.
private struct StationSheet: ViewModifier {
    @Environment(\.isInCard) private var isInCard
    @Environment(\.isOverStatusMap) private var isOverStatusMap
    @Environment(SheetTracker.self) private var sheet: SheetTracker?
    @Environment(\.appTheme) private var theme
    @Binding var detent: PresentationDetent
    @State private var tracker = SheetTracker()

    func body(content: Content) -> some View {
        if isInCard {
            content
        } else if isOverStatusMap {
            content
                .tracksSheet(tracker)
                .environment(\.stationSheet, tracker)
                .onAppear { sheet?.card = tracker }
                .onDisappear { if sheet?.card === tracker { sheet?.card = nil } }
                .presentationDetents([.statusStrip, .statusHalf, .large], selection: $detent)
                // A page opened from it stays as high
                .onChange(of: detent, initial: true) { sheet?.isCardUp = detent == .large }
                .presentationBackgroundInteraction(.enabled(upThrough: .statusHalf))
                .presentationDragIndicator(.visible)
                .presentationBackground(theme.colors.background.color)
        } else {
            content
                .presentationDetents([.fraction(0.7), .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(theme.colors.background.color)
        }
    }
}

extension View {
    /// The service status stack's bar: the title in the heading font, and under it how the page's subject is running
    /// (`StatusSubtitleKey`)
    func statusNavigationBar(title: String) -> some View {
        modifier(StatusNavigationBar(title: title))
    }
}

private struct StatusNavigationBar: ViewModifier {
    let title: String
    @Environment(\.appTheme) private var theme
    @State private var subtitle: StatusSubtitle?

    func body(content: Content) -> some View {
        content
            // The system blue for the page's own controls; the stack's tint is the bar's
            .tint(Color.blue)
            .onPreferenceChange(StatusSubtitleKey.self) { subtitle = $0 }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(title)
                            .font(theme.headingFont(size: 18))
                            .foregroundStyle(theme.colors.text)
                        if let subtitle {
                            ViewThatFits(in: .horizontal) {
                                Text(subtitle.text)
                                if let short = subtitle.short { Text(short) }
                            }
                            .font(.heebo(14, weight: .medium))
                            .foregroundStyle(subtitle.level.ink)
                        }
                    }
                    .lineLimit(1)
                    // The bar doesn't grow with the text
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel([title, subtitle?.text].compactMap(\.self).joined(separator: ", "))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("status-page-title")
                }
            }
    }
}

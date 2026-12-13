import BetterRailKit
import BetterRailUI
import SwiftUI

/// `notifications-setup-screen.tsx`: the station notifications page in the settings: the permission when it's still
/// to be given, the stations being followed (tap one to choose its lines and days), suggestions from the favourite
/// routes, the way to add more, and the trains watched for delays. Each row's edit button opens a menu of what can be
/// changed about it.
struct NotificationsSetupScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appLanguage) private var language
    @Environment(\.appTheme) private var theme
    @State private var showsDenied = false
    @State private var taps = 0

    var body: some View {
        let settings = environment.settings.settings
        let alerts = settings.stationAlerts
        let guards = settings.delayGuards
        let subscriptions = environment.pushSubscriptions
        let permission = subscriptions.permission
        let appAllowed = permission == .granted
        let hasItems = !alerts.isEmpty || !guards.isEmpty
        let statuses = [subscriptions.stationAlerts.status, subscriptions.delayGuards.status]
        let syncFailed = statuses.contains(.failed)
        let syncOffline = !syncFailed && statuses.contains(.offline)
        // Stations of the favourite routes not followed yet, as suggestions
        let followed = Set(alerts.map(\.stationId))
        var suggested: [String] = []
        for route in environment.favorites.routes {
            for id in [route.originId, route.destinationId]
            where !followed.contains(id) && !suggested.contains(id) && environment.stations[id] != nil {
                suggested.append(id)
            }
        }

        return ScrollView {
            VStack(alignment: .leading, spacing: Spacing[4]) {
                Text(
                    Localized.string(
                        appAllowed || permission == nil
                            ? "stationAlerts.setupContent"
                            : hasItems ? "stationAlerts.offWarning" : "stationAlerts.requestPermission")
                )
                .font(.heebo(16))
                .foregroundStyle(!appAllowed && permission != nil && hasItems ? theme.colors.error : theme.colors.label)

                if let permission, permission != .granted {
                    Button(
                        Localized.string(
                            permission == .denied ? "stationAlerts.openSettings" : "stationAlerts.enableNotifications")
                    ) {
                        if permission == .denied { return PushSubscriptions.openSettings() }
                        Task {
                            if await !subscriptions.ensurePermission(source: "settings") { showsDenied = true }
                        }
                    }
                    .buttonStyle(.themedGlass())
                    .accessibilityIdentifier("station-alerts-enable")
                }

                if appAllowed, syncFailed {
                    Text(Localized.string("stationAlerts.syncFailed")).font(.heebo(14))
                        .foregroundStyle(theme.colors.error).accessibilityIdentifier("push-sync-failed")
                }
                if appAllowed, syncOffline {
                    Text(Localized.string("stationAlerts.syncOffline")).font(.heebo(14))
                        .foregroundStyle(theme.colors.label).accessibilityIdentifier("push-sync-offline")
                }

                section(Localized.string("stationAlerts.stations")) {
                    if alerts.isEmpty { empty(Localized.string("stationAlerts.noStations")) }
                    ForEach(alerts, id: \.stationId) { alert in
                        if let station = environment.stations[alert.stationId] {
                            StationListItem(
                                stationId: station.id, title: station.name(in: language),
                                subtitle: Self.alertSummary(alert), onSelect: { openStation(alert.stationId) },
                                actions: [
                                    .init(title: Localized.string("stationAlerts.chooseLines"), systemImage: "tram") {
                                        openStation(alert.stationId)
                                    },
                                    .init(
                                        title: Localized.string("stationAlerts.remove"), systemImage: "trash",
                                        destructive: true
                                    ) { remove(alert.stationId) },
                                ]
                            )
                            .accessibilityIdentifier("station-alert-\(alert.stationId)")
                        }
                    }
                    AddRow(label: Localized.string("stationAlerts.selectStations")) {
                        taps += 1
                        router.open(.settings(.notificationsStations))
                    }
                    .accessibilityIdentifier("station-alerts-select")
                    if !alerts.isEmpty { footnote(Localized.string("stationAlerts.tapToChooseLines")) }
                }

                if !suggested.isEmpty {
                    section(Localized.string("stationAlerts.fromFavorites")) {
                        ForEach(suggested, id: \.self) { stationId in
                            StationListItem(
                                stationId: stationId,
                                title: environment.stations[stationId]?.name(in: language) ?? stationId,
                                onSelect: { add(stationId) }
                            )
                            .accessibilityIdentifier("station-alert-suggested-\(stationId)")
                        }
                    }
                }

                section(Localized.string("delayGuard.settingsTitle")) {
                    if guards.isEmpty { empty(Localized.string("delayGuard.noGuards")) }
                    ForEach(guards) { delayGuard in
                        let origin = environment.stations[delayGuard.originStationId]?.name(in: language)
                        StationListItem(
                            stationId: delayGuard.originStationId,
                            title: "\(origin ?? delayGuard.originStationId)\n"
                                + Localized.string(
                                    "common.toStationName", StatusText.stationName(delayGuard.destinationStationId)),
                            subtitle: Self.guardSummary(delayGuard), titleLines: 2,
                            onSelect: { openGuard(delayGuard) },
                            actions: [
                                .init(title: Localized.string("delayGuard.changeThreshold"), systemImage: "clock.badge") {
                                    openGuard(delayGuard)
                                },
                                .init(
                                    title: Localized.string("stationAlerts.remove"), systemImage: "trash",
                                    destructive: true
                                ) { removeGuard(delayGuard) },
                            ]
                        )
                        .accessibilityIdentifier("delay-guard-\(delayGuard.key)")
                    }
                }

                footnote(Localized.string("stationAlerts.note"))
            }
            .padding(Spacing[4])
            .padding(.bottom, Spacing[5])
        }
        .scrollIndicators(.hidden)
        .legacyOpaqueNavigationBar(title: Localized.string("stationAlerts.settingsTitle"))
        .haptic(.impactLight, trigger: taps)
        .notificationsDeniedAlert(
            isPresented: $showsDenied, title: "stationAlerts.settingsTitle", message: "stationAlerts.permissionDenied")
        .task { await subscriptions.refreshPermission() }
        .accessibilityIdentifier("notifications-setup")
    }

    /// "All lines", or how many of them, and the days when not always, for a station's row (`alertSummary`)
    static func alertSummary(_ alert: StationAlert) -> String {
        let lines =
            switch alert.lineIds?.count {
            case nil: Localized.string("stationAlerts.allLines")
            case 1: Localized.string("stationAlerts.oneLine")
            case let count?: Localized.string("stationAlerts.someLines", count)
            }
        guard let days = alert.dayTypes?.map(StatusText.dayTypeLabel).joined(separator: ", ") else { return lines }
        return "\(lines) · \(days)"
    }

    /// "Train 407 · 09:08 · 10 min late": the train, when it leaves, and from how late the rider hears (`guardSummary`)
    static func guardSummary(_ delayGuard: DelayGuard) -> String {
        Localized.string("delayGuard.train", delayGuard.trainNumber, delayGuard.departureTime) + " · "
            + Localized.string("delayGuard.minutesLate", delayGuard.thresholdMinutes)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Spacing[2]) {
            Text(title).font(.heebo(20, weight: .bold)).foregroundStyle(theme.colors.text)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(.top, Spacing[3])
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.heebo(14)).foregroundStyle(theme.colors.label)
    }

    private func footnote(_ text: String) -> some View {
        Text(text).font(.heebo(13)).foregroundStyle(theme.colors.label)
    }

    private func openStation(_ stationId: String) {
        taps += 1
        router.open(.notificationsStation(stationId: stationId))
    }

    private func remove(_ stationId: String) {
        taps += 1
        environment.telemetry.track("station_alert_disabled", ["stationId": stationId, "source": "settings"])
        try? environment.settings.update { $0.stationAlerts.removeStationAlert(stationId) }
    }

    /// Asked before the station is added, as the station card does
    private func add(_ stationId: String) {
        taps += 1
        Task {
            guard await environment.pushSubscriptions.ensurePermission(source: "favorites") else {
                return showsDenied = true
            }
            environment.telemetry.track("station_alert_enabled", ["stationId": stationId, "source": "favorites"])
            try? environment.settings.update { $0.stationAlerts.setStationAlert(stationId) }
        }
    }

    private func openGuard(_ delayGuard: DelayGuard) {
        taps += 1
        environment.navigationParams.delayGuardDraft = DelayGuardDraft(delayGuard)
        router.open(.notificationsTrain)
    }

    private func removeGuard(_ delayGuard: DelayGuard) {
        taps += 1
        environment.telemetry.track(
            "delay_guard_disabled", ["trainNumber": delayGuard.trainNumber, "source": "settings"])
        try? environment.settings.update { $0.delayGuards.removeDelayGuard(key: delayGuard.key) }
    }
}

/// A menu item behind a row's edit button (`ContextMenuAction`)
struct RowAction {
    let title: String
    let systemImage: String
    var destructive = false
    let action: () -> Void

    init(title: String, systemImage: String, destructive: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.destructive = destructive
        self.action = action
    }
}

/// `station-list-item.tsx`: a station row: its photo (checked when selected), its name, what it's set to, and a menu
/// of what can be changed. The edit button sits beside the row's own button rather than inside it, so VoiceOver
/// reaches both.
struct StationListItem: View {
    let stationId: String
    let title: String
    var subtitle: String?
    var titleLines = 1
    var selected: Bool?
    var onSelect: () -> Void = {}
    var actions: [RowAction] = []

    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: Spacing[3]) {
            Button(action: onSelect) {
                HStack(spacing: Spacing[3]) {
                    ZStack {
                        StationPhoto(stationId: stationId)
                            .frame(width: 56, height: 56)
                            .blur(radius: selected == true ? 5 : 0)
                            .clipShape(.rect(cornerRadius: 12, style: .continuous))
                            .overlay {
                                if selected == true {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(theme.colors.primary, lineWidth: 3)
                                }
                            }
                        if selected == true {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 24))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, theme.colors.primary.color)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .animation(.easeOut(duration: 0.15), value: selected)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.heebo(17, weight: .medium)).foregroundStyle(theme.colors.text)
                            .lineLimit(titleLines)
                        if let subtitle {
                            Text(subtitle).font(.heebo(14)).foregroundStyle(theme.colors.label).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(ScaleOnPressStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([title, subtitle].compactMap(\.self).joined(separator: ", "))
            .accessibilityAddTraits(selected == true ? [.isButton, .isSelected] : .isButton)

            if !actions.isEmpty {
                Menu {
                    ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                        Button(role: action.destructive ? .destructive : nil, action: action.action) {
                            Label(action.title, systemImage: action.systemImage)
                        }
                    }
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color(uiColor: .systemBlue))
                        .frame(width: 40, height: 40)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
                .accessibilityLabel(Localized.string("stationAlerts.edit"))
            }
        }
        .padding(.vertical, Spacing[1])
    }
}

/// RN's `TouchableScale`: the row shrinks a little while held
struct ScaleOnPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

/// The way to add stations: a row among the rows, with a plus where a station's photo would be
private struct AddRow: View {
    let label: String
    let action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing[3]) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color(uiColor: .systemBlue))
                    .frame(width: 56, height: 56)
                    .background(theme.colors.inputPlaceholderBackground, in: .rect(cornerRadius: 12, style: .continuous))
                Text(label).font(.heebo(17, weight: .medium)).foregroundStyle(theme.colors.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(ScaleOnPressStyle())
        .padding(.vertical, Spacing[1])
    }
}

/// `notifications-select-stations-screen.tsx`: every station, searchable, each toggling whether it's followed (on
/// every line; its card narrows that)
struct NotificationsSelectStationsScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appLanguage) private var language
    @Environment(\.dismiss) private var dismiss
    @State private var searchTerm = ""
    @State private var showsDenied = false
    @State private var taps = 0

    var body: some View {
        let followed = Set(environment.settings.settings.stationAlerts.map(\.stationId))
        let stations = searchTerm.isEmpty ? environment.stations.all : StationSearch.bundled.search(searchTerm)
        List(stations, id: \.id) { station in
            StationListItem(
                stationId: station.id, title: station.name(in: language), selected: followed.contains(station.id),
                onSelect: { toggle(station.id, followed: followed.contains(station.id)) }
            )
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .accessibilityIdentifier("station-alert-option-\(station.id)")
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.immediately)
        .legacyOpaqueNavigationBar(title: Localized.string("stationAlerts.selectStations"))
        .searchable(text: $searchTerm, placement: .navigationBarDrawer(displayMode: .always))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(Localized.string("common.done") + " (\(followed.count))") { dismiss() }
                    .accessibilityIdentifier("station-alerts-done")
            }
        }
        .haptic(.impactLight, trigger: taps)
        .notificationsDeniedAlert(
            isPresented: $showsDenied, title: "stationAlerts.settingsTitle", message: "stationAlerts.permissionDenied")
    }

    private func toggle(_ stationId: String, followed: Bool) {
        taps += 1
        if followed {
            environment.telemetry.track("station_alert_disabled", ["stationId": stationId, "source": "select_stations"])
            try? environment.settings.update { $0.stationAlerts.removeStationAlert(stationId) }
            return
        }
        // Asked before the first station is added, as the station card does
        Task {
            guard await environment.pushSubscriptions.ensurePermission(source: "select_stations") else {
                return showsDenied = true
            }
            environment.telemetry.track("station_alert_enabled", ["stationId": stationId, "source": "select_stations"])
            try? environment.settings.update { $0.stationAlerts.setStationAlert(stationId) }
        }
    }
}

/// `station-alert-edit-screen.tsx`: one station's notifications, from the settings: the switch, which of its lines
/// and which days count, and a way on to its card
struct StationAlertEditScreen: View {
    let stationId: String

    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appLanguage) private var language
    @Environment(\.appTheme) private var theme
    @State private var taps = 0

    var body: some View {
        if let station = environment.stations[stationId] {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing[4]) {
                    HStack(spacing: Spacing[3]) {
                        if StationPhotos.image(for: stationId) != nil {
                            StationPhoto(stationId: stationId)
                                .frame(width: 64, height: 64)
                                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                        }
                        Text(station.name(in: language)).font(.heebo(22, weight: .bold))
                            .accessibilityAddTraits(.isHeader)
                    }
                    StationAlertsCard(stationId: stationId, source: "settings")
                    Button {
                        taps += 1
                        router.openServiceStatusStation(stationId)
                    } label: {
                        Text(Localized.string("stationAlerts.openStationCard")).font(.heebo(16, weight: .semibold))
                            .foregroundStyle(theme.colors.link)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(.isLink)
                    .accessibilityIdentifier("station-alert-open-card")
                }
                .padding(Spacing[4])
            }
            .scrollIndicators(.hidden)
            .legacyOpaqueNavigationBar(title: station.name(in: language))
            .haptic(.impactLight, trigger: taps)
            .accessibilityIdentifier("station-alert-edit")
        }
    }
}

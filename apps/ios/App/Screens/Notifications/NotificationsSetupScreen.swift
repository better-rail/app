import BetterRailKit
import BetterRailUI
import SwiftUI

/// `notifications-setup-screen.tsx`: the station notifications page, opened from the service status bar: the
/// permission when it is still to be given, the stations being followed (tap one to choose its lines and days),
/// suggestions from the favourite routes, and the way to add more. Each row's edit button opens a menu of what can be changed about it. RN's section
/// for trains watched for delays isn't here: Delay Notifications aren't in the native app.
struct NotificationsSetupScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appLanguage) private var language
    @State private var permission: NotificationPermission?
    @State private var showsDenied = false
    @State private var showsLimit = false
    @State private var taps = 0

    var body: some View {
        let alerts = environment.settings.settings.stationAlerts
        let stations = environment.stations
        NotificationsSetupContent(
            alerts: alerts.filter { stations[$0.stationId] != nil },
            suggested: suggested(alerts),
            permission: permission, syncStatus: environment.stationAlerts.status,
            requestPermission: {
                Task {
                    let allowed = await environment.ensureNotifications(source: "settings")
                    permission = await NotificationPermission.current()
                    if !allowed { showsDenied = true }
                }
            },
            openStation: { id in
                taps += 1
                router.open(.stationAlertSettings(stationId: id))
            },
            remove: { id in
                taps += 1
                environment.unfollowStation(id, source: "settings")
            },
            add: add,
            selectStations: { router.open(.settings(.notificationsStations)) }
        )
        .haptic(.impactLight, trigger: taps)
        .readsNotificationPermission(into: $permission)
        .notificationsDeniedAlert(isPresented: $showsDenied, title: Localized.string("stationAlerts.settingsTitle"))
        .stationLimitAlert(isPresented: $showsLimit)
        .statusNavigationBar(title: Localized.string("stationAlerts.settingsTitle"))
    }

    /// Stations of the favourite routes not followed yet, as suggestions
    private func suggested(_ alerts: [StationAlert]) -> [String] {
        var seen = Set(alerts.map(\.stationId))
        return environment.favorites.routes.flatMap { [$0.originId, $0.destinationId] }.filter {
            environment.stations[$0] != nil && seen.insert($0).inserted
        }
    }

    /// Asked before the station is added, as the station card does
    private func add(_ stationId: String) {
        taps += 1
        Task {
            let result = await environment.followStation(stationId, source: "favorites", permissionSource: "favorites")
            permission = await NotificationPermission.current()
            switch result {
            case .followed: break
            case .notificationsOff: showsDenied = true
            case .full: showsLimit = true
            }
        }
    }
}

struct NotificationsSetupContent: View {
    let alerts: [StationAlert]
    /// Stations to suggest, by id
    var suggested: [String] = []
    /// nil until it is read
    var permission: NotificationPermission?
    var syncStatus: PushSyncStatus?
    var requestPermission: () -> Void = {}
    var openStation: (String) -> Void = { _ in }
    var remove: (String) -> Void = { _ in }
    var add: (String) -> Void = { _ in }
    var selectStations: () -> Void = {}

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language

    private var stations: Stations { (try? Stations.current.get()) ?? Stations([]) }

    var body: some View {
        let isAllowed = permission == .granted
        let isOff = permission != nil && !isAllowed
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing[5]) {
                Text(
                    !isOff
                        ? Localized.string("stationAlerts.setupContent")
                        : alerts.isEmpty
                            ? Localized.string("stationAlerts.requestPermission")
                            // Native-only: the RN warning also names trains, from the Delay Notifications the native apps dropped
                            : NativeStrings.string("stationAlerts.offWarningStations")
                )
                .font(.heebo(15))
                .foregroundStyle(isOff && !alerts.isEmpty ? theme.colors.error : theme.colors.label)
                .padding(.horizontal, Spacing[1])

                if isOff {
                    Button(
                        Localized.string(
                            permission == .denied ? "stationAlerts.openSettings" : "stationAlerts.enableNotifications"),
                        action: permission == .denied ? NotificationPermission.openSettings : requestPermission
                    )
                    .buttonStyle(.themedGlass())
                    .accessibilityIdentifier("station-alerts-enable")
                }
                if isAllowed, syncStatus == .failed {
                    note(Localized.string("stationAlerts.syncFailed"), color: theme.colors.error.color)
                        .accessibilityIdentifier("push-sync-failed")
                } else if isAllowed, syncStatus == .offline {
                    note(Localized.string("stationAlerts.syncOffline")).accessibilityIdentifier("push-sync-offline")
                }

                section(Localized.string("stationAlerts.stations")) {
                    if alerts.isEmpty { note(Localized.string("stationAlerts.noStations")) }
                    ForEach(alerts) { alert in
                        StationListItem(
                            stationId: alert.stationId, title: name(alert.stationId), subtitle: Self.summary(alert),
                            identifier: "station-alert-\(alert.stationId)"
                        ) {
                            openStation(alert.stationId)
                        } menu: {
                            Button(Localized.string("stationAlerts.chooseLines"), systemImage: "tram") {
                                openStation(alert.stationId)
                            }
                            Button(Localized.string("stationAlerts.remove"), systemImage: "trash", role: .destructive) {
                                remove(alert.stationId)
                            }
                        }
                    }
                    addRow
                    if !alerts.isEmpty { note(Localized.string("stationAlerts.tapToChooseLines")) }
                }

                if !suggested.isEmpty {
                    section(Localized.string("stationAlerts.fromFavorites")) {
                        ForEach(suggested, id: \.self) { id in
                            StationListItem(
                                stationId: id, title: name(id), identifier: "station-alert-suggested-\(id)"
                            ) { add(id) }
                        }
                    }
                }

                note(Localized.string("stationAlerts.note"))
            }
            .padding(.horizontal, Spacing[4])
            .padding(.top, Spacing[2])
            .padding(.bottom, Spacing[5])
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .background(theme.colors.background)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
    }

    private func name(_ stationId: String) -> String { stations[stationId]?.name(in: language) ?? "" }

    /// "All lines", or how many of them, and the days when not always, for a station's row (`alertSummary`)
    static func summary(_ alert: StationAlert) -> String {
        let lines =
            switch alert.lineIds?.count {
            case nil: Localized.string("stationAlerts.allLines")
            case 1: Localized.string("stationAlerts.oneLine")
            case let count?: Localized.string("stationAlerts.someLines", count)
            }
        guard let days = alert.dayTypes, !days.isEmpty else { return lines }
        let names = days.map { Localized.string("serviceStatus.dayType.\($0.rawValue)") }.joined(separator: ", ")
        return "\(lines) · \(names)"
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Spacing[3]) {
            Text(title)
                .font(.heebo(15, weight: .semibold))
                .foregroundStyle(theme.colors.label)
                .padding(.horizontal, Spacing[1])
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func note(_ text: String, color: Color? = nil) -> some View {
        Text(text)
            .font(.heebo(14))
            .foregroundStyle(color ?? theme.colors.label.color)
            .padding(.horizontal, Spacing[1])
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The way to add stations: a row among the rows, with a plus where a station's photo would be
    private var addRow: some View {
        Button(action: selectStations) {
            HStack(spacing: Spacing[3]) {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color.blue)
                    .frame(width: 40, height: 40)
                    .background(theme.colors.inputPlaceholderBackground, in: .circle)
                    .accessibilityHidden(true)
                Text(Localized.string("stationAlerts.selectStations"))
                    .font(.heebo(17, weight: .medium))
                    .foregroundStyle(theme.colors.primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(Spacing[3])
            .background(theme.colors.secondaryBackground, in: .rect(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.1), radius: 0.5)
            .contentShape(.rect)
        }
        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.7))
        .accessibilityIdentifier("station-alerts-select")
    }
}

#if DEBUG
#Preview("Station notifications") {
    NavigationStack {
        NotificationsSetupContent(
            alerts: [
                StationAlert(stationId: "3700"), StationAlert(stationId: "680", lineIds: ["9"], dayTypes: [.weekday]),
            ],
            suggested: ["2300"], permission: .granted, syncStatus: .offline)
    }
    .appLanguage(.english)
}

#Preview("Station notifications, off, Hebrew") {
    NavigationStack {
        NotificationsSetupContent(alerts: [StationAlert(stationId: "3700")], permission: .denied)
    }
    .appLanguage(.hebrew)
}
#endif

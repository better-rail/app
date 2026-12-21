import BetterRailKit
import BetterRailUI
import SwiftUI

/// Station Notifications hub: single screen managing followed stations, quick-add suggestions from the rider's
/// planned and favorite routes, permission/sync status banners, and modal sheets for picking stations or editing
/// per-station line/day filters.
struct NotificationsSetupScreen: View {
    /// Opens the Add Stations sheet on appear (used by legacy `settings/notifications-stations` deep links)
    var opensPickerOnAppear = false
    /// Opens a station's configuration sheet on appear (used by legacy `settings/notifications-station` deep links)
    var initialStationId: String?

    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appLanguage) private var language

    @State private var permission: NotificationPermission?
    @State private var showsPicker = false
    @State private var editingStation: StationSheetTarget?
    @State private var showsDenied = false
    @State private var showsLimit = false
    @State private var showsTurnOffAll = false
    @State private var handledInitialAction = false
    @State private var taps = 0

    var body: some View {
        let alerts = environment.settings.settings.stationAlerts.filter { environment.stations[$0.stationId] != nil }
        let suggested = StationAlertSuggestions.stationIds(
            followed: alerts,
            plannedOriginId: environment.settings.routePlan.originId,
            plannedDestinationId: environment.settings.routePlan.destinationId,
            favorites: environment.favorites.routes,
            knownStations: environment.stations,
            limit: alerts.isEmpty ? 4 : 5
        )
        let isFull = alerts.count >= [StationAlert].maxStations

        NotificationsHubContent(
            alerts: alerts,
            suggested: isFull ? [] : suggested,
            isFull: isFull,
            permission: permission,
            syncStatus: environment.stationAlerts.status,
            requestPermission: requestPermission,
            retrySync: {
                taps += 1
                environment.stationAlerts.syncNow()
            },
            openStation: { id in
                taps += 1
                editingStation = StationSheetTarget(id: id)
            },
            openStationDetails: { id in
                taps += 1
                environment.telemetry.track("station_alert_opened", ["stationId": id])
                router.open(.serviceStation(stationId: id))
            },
            removeStation: { id in
                taps += 1
                environment.unfollowStation(id, source: "settings")
            },
            quickAdd: quickAdd,
            openAddStations: {
                taps += 1
                showsPicker = true
            },
            requestTurnOffAll: {
                taps += 1
                showsTurnOffAll = true
            }
        )
        .haptic(.impactLight, trigger: taps)
        .readsNotificationPermission(into: $permission)
        .notificationsDeniedAlert(isPresented: $showsDenied, title: Localized.string("stationAlerts.settingsTitle"))
        .stationLimitAlert(isPresented: $showsLimit)
        .alert(NativeStrings.string("stationAlerts.turnOffAllTitle"), isPresented: $showsTurnOffAll) {
            Button(Localized.string("common.cancel"), role: .cancel) {}
            Button(NativeStrings.string("stationAlerts.turnOffConfirm"), role: .destructive) {
                environment.unfollowAllStations(source: "settings")
            }
        } message: {
            Text(NativeStrings.string("stationAlerts.turnOffAllMessage"))
        }
        .statusNavigationBar(title: Localized.string("stationAlerts.settingsTitle"))
        .toolbar {
            if !alerts.isEmpty && !isFull {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        taps += 1
                        showsPicker = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(NativeStrings.string("stationAlerts.addStation"))
                    .accessibilityIdentifier("station-alerts-add-button")
                }
            }
        }
        .sheet(isPresented: $showsPicker) {
            AddStationsSheet()
                .appLanguage(language)
        }
        .sheet(item: $editingStation) { target in
            StationAlertSheet(
                stationId: target.id,
                source: "settings",
                onOpenStationCard: {
                    editingStation = nil
                    environment.telemetry.track("station_alert_opened", ["stationId": target.id])
                    router.open(.serviceStation(stationId: target.id))
                }
            )
            .appLanguage(language)
        }
        .onAppear {
            guard !handledInitialAction else { return }
            handledInitialAction = true
            if let id = initialStationId, environment.stations[id] != nil {
                editingStation = StationSheetTarget(id: id)
            } else if opensPickerOnAppear {
                showsPicker = true
            }
        }
    }

    private func requestPermission() {
        taps += 1
        Task {
            let allowed = await environment.ensureNotifications(source: "settings")
            permission = await NotificationPermission.current()
            if !allowed { showsDenied = true }
        }
    }

    private func quickAdd(_ stationId: String) {
        taps += 1
        Task {
            let result = await environment.followStation(
                stationId, source: "favorites", permissionSource: "favorites")
            permission = await NotificationPermission.current()
            switch result {
            case .followed: break
            case .notificationsOff: showsDenied = true
            case .full: showsLimit = true
            }
        }
    }
}

private struct StationSheetTarget: Identifiable {
    let id: String
}

struct NotificationsHubContent: View {
    let alerts: [StationAlert]
    var suggested: [String] = []
    var isFull = false
    var permission: NotificationPermission?
    var syncStatus: PushSyncStatus?
    var requestPermission: () -> Void = {}
    var retrySync: () -> Void = {}
    var openStation: (String) -> Void = { _ in }
    var openStationDetails: (String) -> Void = { _ in }
    var removeStation: (String) -> Void = { _ in }
    var quickAdd: (String) -> Void = { _ in }
    var openAddStations: () -> Void = {}
    var requestTurnOffAll: () -> Void = {}

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language

    private var stations: Stations { (try? Stations.current.get()) ?? Stations([]) }

    var body: some View {
        let isAllowed = permission == .granted
        let isOff = permission != nil && !isAllowed

        ScrollView {
            VStack(alignment: .leading, spacing: Spacing[5]) {
                if alerts.isEmpty {
                    emptyHero(isDenied: permission == .denied)
                } else {
                    if isOff {
                        StationAlertsPausedBanner(
                            title: NativeStrings.string("stationAlerts.alertsPaused"),
                            message: NativeStrings.string("stationAlerts.offWarningStations"),
                            buttonTitle: Localized.string(
                                permission == .denied
                                    ? "stationAlerts.openSettings"
                                    : "stationAlerts.enableNotifications"),
                            action: permission == .denied ? NotificationPermission.openSettings : requestPermission
                        )
                    } else if syncStatus == .failed {
                        syncFailedBanner
                    } else if syncStatus == .offline {
                        syncOfflineBanner
                    }

                    followedSection
                }

                if !suggested.isEmpty {
                    suggestionsSection
                }

                if !alerts.isEmpty {
                    turnOffAllButton
                }

                Text(Localized.string("stationAlerts.note"))
                    .font(.heebo(13))
                    .foregroundStyle(theme.colors.label)
                    .padding(.horizontal, Spacing[2])
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Spacing[4])
            .padding(.top, Spacing[3])
            .padding(.bottom, Spacing[6])
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.snappy(duration: 0.25), value: alerts.map(\.stationId))
        }
        .scrollIndicators(.hidden)
        .background(theme.colors.background)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("station-notifications-hub")
    }

    // MARK: Empty state

    private func emptyHero(isDenied: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return VStack(spacing: Spacing[4]) {
            Image(systemName: isDenied ? "bell.slash.fill" : "bell.badge.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(isDenied ? theme.colors.error : theme.colors.primary)
                .frame(width: 60, height: 60)
                .background(
                    (isDenied ? theme.colors.error.color : theme.colors.primary.color).opacity(0.12),
                    in: .circle
                )
                .accessibilityHidden(true)

            VStack(spacing: Spacing[2]) {
                Text(NativeStrings.string("stationAlerts.emptyTitle"))
                    .font(.heebo(20, weight: .bold))
                    .foregroundStyle(theme.colors.text)
                    .multilineTextAlignment(.center)
                Text(Localized.string("stationAlerts.setupContent"))
                    .font(.heebo(15))
                    .foregroundStyle(theme.colors.label)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if isDenied {
                VStack(spacing: Spacing[2]) {
                    Text(Localized.string("stationAlerts.permissionDenied"))
                        .font(.heebo(14))
                        .foregroundStyle(theme.colors.error)
                        .multilineTextAlignment(.center)
                    Button(Localized.string("stationAlerts.openSettings"), action: NotificationPermission.openSettings)
                        .buttonStyle(.themedGlass(.primary))
                        .accessibilityIdentifier("station-alerts-enable")
                }
                .padding(.top, Spacing[1])
            } else {
                Button(action: openAddStations) {
                    HStack(spacing: Spacing[2]) {
                        Image(systemName: "plus")
                            .font(.system(size: 15, weight: .bold))
                        Text(Localized.string("stationAlerts.selectStations"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.themedGlass(.primary))
                .accessibilityIdentifier("station-alerts-select")
            }
        }
        .padding(.horizontal, Spacing[5])
        .padding(.vertical, Spacing[5])
        .frame(maxWidth: .infinity)
        .background(theme.colors.secondaryBackground, in: shape)
        .clipShape(shape)
    }

    // MARK: Followed stations

    private var followedSection: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(alignment: .leading, spacing: Spacing[2]) {
            HStack {
                Text(Localized.string("stationAlerts.stations"))
                    .font(.heebo(13, weight: .semibold))
                    .foregroundStyle(theme.colors.label)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text(
                    alerts.count >= 20
                        ? "\(alerts.count) / \([StationAlert].maxStations)"
                        : NativeStrings.plural("stationAlerts.stationCount", alerts.count)
                )
                .font(.heebo(13, weight: .medium))
                .foregroundStyle(theme.colors.label)
            }
            .padding(.horizontal, Spacing[2])

            VStack(spacing: 0) {
                ForEach(Array(alerts.enumerated()), id: \.element.id) { index, alert in
                    if index > 0 {
                        Rectangle()
                            .fill(theme.colors.separator)
                            .frame(height: 1 / 3)
                            .padding(.leading, Spacing[4] + 40 + Spacing[3])
                            .accessibilityHidden(true)
                    }
                    followedRow(alert)
                }

                if !isFull {
                    Rectangle()
                        .fill(theme.colors.separator)
                        .frame(height: 1 / 3)
                        .padding(.leading, Spacing[4] + 40 + Spacing[3])
                        .accessibilityHidden(true)
                    addRow
                }
            }
            .background(theme.colors.secondaryBackground, in: shape)
            .clipShape(shape)

            if isFull {
                Text(NativeStrings.string("stationAlerts.stationLimit"))
                    .font(.heebo(13))
                    .foregroundStyle(theme.colors.label)
                    .padding(.horizontal, Spacing[2])
            }
        }
    }

    private func followedRow(_ alert: StationAlert) -> some View {
        let title = name(alert.stationId)
        let summary = StationAlertSummary(alert: alert, language: language)
        return Button {
            openStation(alert.stationId)
        } label: {
            HStack(spacing: Spacing[3]) {
                StationAlertAvatar(stationId: alert.stationId, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.heebo(16, weight: .semibold))
                        .foregroundStyle(theme.colors.text)
                        .lineLimit(1)
                    StationAlertSummaryLabel(summary: summary, fontSize: 14)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.colors.label.color.opacity(0.7))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing[4])
            .padding(.vertical, 12)
            .frame(minHeight: 62)
            .contentShape(.rect)
        }
        .buttonStyle(StatusRowButtonStyle())
        .contextMenu {
            Button(
                NativeStrings.string(
                    RailLines.callingOnAnyDay(at: alert.stationId).count > 1
                        ? "stationAlerts.customize" : "stationAlerts.customizeDays"),
                systemImage: "slider.horizontal.3"
            ) {
                openStation(alert.stationId)
            }
            Button(Localized.string("stationAlerts.openStationCard"), systemImage: "tram") {
                openStationDetails(alert.stationId)
            }
            Button(NativeStrings.string("stationAlerts.turnOffStation"), systemImage: "bell.slash", role: .destructive) {
                removeStation(alert.stationId)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(summary.accessibilityText)")
        .accessibilityIdentifier("station-alert-\(alert.stationId)")
    }

    private var addRow: some View {
        Button(action: openAddStations) {
            HStack(spacing: Spacing[3]) {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(theme.colors.primary)
                    .frame(width: 40, height: 40)
                    .background(theme.colors.primary.color.opacity(0.12), in: .circle)
                    .accessibilityHidden(true)
                Text(NativeStrings.string("stationAlerts.addStation"))
                    .font(.heebo(16, weight: .semibold))
                    .foregroundStyle(theme.colors.primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Spacing[4])
            .padding(.vertical, 10)
            .frame(minHeight: 58)
            .contentShape(.rect)
        }
        .buttonStyle(StatusRowButtonStyle())
        .accessibilityIdentifier("station-alerts-select")
    }

    // MARK: Suggestions

    private var suggestionsSection: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(alignment: .leading, spacing: Spacing[2]) {
            Text(NativeStrings.string("stationAlerts.fromYourRoutes"))
                .font(.heebo(13, weight: .semibold))
                .foregroundStyle(theme.colors.label)
                .padding(.horizontal, Spacing[2])
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                ForEach(Array(suggested.enumerated()), id: \.element) { index, stationId in
                    if index > 0 {
                        Rectangle()
                            .fill(theme.colors.separator)
                            .frame(height: 1 / 3)
                            .padding(.leading, Spacing[4] + 38 + Spacing[3])
                            .accessibilityHidden(true)
                    }
                    suggestionRow(stationId)
                }
            }
            .background(theme.colors.secondaryBackground, in: shape)
            .clipShape(shape)
        }
    }

    private func suggestionRow(_ stationId: String) -> some View {
        let title = name(stationId)
        return Button {
            quickAdd(stationId)
        } label: {
            HStack(spacing: Spacing[3]) {
                StationAlertAvatar(stationId: stationId, size: 38)
                Text(title)
                    .font(.heebo(16, weight: .medium))
                    .foregroundStyle(theme.colors.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                    Text(NativeStrings.string("stationAlerts.add"))
                        .font(.heebo(13, weight: .semibold))
                }
                .foregroundStyle(theme.colors.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(theme.colors.primary.color.opacity(0.12), in: .capsule)
                .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing[4])
            .padding(.vertical, 10)
            .frame(minHeight: 56)
            .contentShape(.rect)
        }
        .buttonStyle(StatusRowButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(NativeStrings.string("stationAlerts.add")), \(title)")
        .accessibilityIdentifier("station-alert-suggested-\(stationId)")
    }

    // MARK: Sync banners & turn-off all

    private var syncFailedBanner: some View {
        HStack(spacing: Spacing[3]) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16))
                .foregroundStyle(theme.colors.error)
                .accessibilityHidden(true)
            Text(Localized.string("stationAlerts.syncFailed"))
                .font(.heebo(14))
                .foregroundStyle(theme.colors.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(Localized.string("common.tryAgain"), action: retrySync)
                .font(.heebo(14, weight: .semibold))
                .foregroundStyle(theme.colors.link)
        }
        .padding(Spacing[3])
        .background(theme.colors.error.color.opacity(0.08), in: .rect(cornerRadius: 14, style: .continuous))
        .accessibilityIdentifier("push-sync-failed")
    }

    private var syncOfflineBanner: some View {
        HStack(spacing: Spacing[3]) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.colors.label)
                .accessibilityHidden(true)
            Text(Localized.string("stationAlerts.syncOffline"))
                .font(.heebo(14))
                .foregroundStyle(theme.colors.label)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Spacing[3])
        .background(theme.colors.secondaryBackground, in: .rect(cornerRadius: 14, style: .continuous))
        .accessibilityIdentifier("push-sync-offline")
    }

    private var turnOffAllButton: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button(action: requestTurnOffAll) {
            HStack(spacing: Spacing[2]) {
                Image(systemName: "bell.slash")
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityHidden(true)
                Text(NativeStrings.string("stationAlerts.turnOffAll"))
                    .font(.heebo(16, weight: .semibold))
            }
            .foregroundStyle(theme.colors.error)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(theme.colors.secondaryBackground, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.7))
        .accessibilityIdentifier("station-alerts-turn-off-all")
    }

    private func name(_ stationId: String) -> String { stations[stationId]?.name(in: language) ?? "" }
}

#if DEBUG
#Preview("Hub — Active (Hebrew)") {
    NavigationStack {
        NotificationsHubContent(
            alerts: [
                StationAlert(stationId: "3700"),
                StationAlert(stationId: "680", lineIds: ["2"], dayTypes: [.weekday, .night]),
            ],
            suggested: ["2300", "2800"],
            permission: .granted
        )
    }
    .appLanguage(.hebrew)
}

#Preview("Hub — Empty (English)") {
    NavigationStack {
        NotificationsHubContent(
            alerts: [],
            suggested: ["3700", "2100"],
            permission: .undetermined
        )
    }
    .appLanguage(.english)
}

#Preview("Hub — Paused (Hebrew)") {
    NavigationStack {
        NotificationsHubContent(
            alerts: [StationAlert(stationId: "3700")],
            permission: .denied
        )
    }
    .appLanguage(.hebrew)
}
#endif

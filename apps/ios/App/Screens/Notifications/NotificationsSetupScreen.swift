import BetterRailKit
import BetterRailUI
import SwiftUI

/// Station Notifications hub: calm, continuous native inset-grouped `List` with `.swipeActions`, `.onDelete` +
/// `EditButton`, instant Undo bar, leading line-color indicators, and modal sheets for picking or editing stations.
struct NotificationsSetupScreen: View {
    /// Opens the Add Stations sheet on appear (used by legacy `settings/notifications-stations` deep links)
    var opensPickerOnAppear = false
    /// Opens a station's configuration sheet on appear (used by legacy `settings/notifications-station` deep links)
    var initialStationId: String?

    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appLanguage) private var language
    @Environment(\.appTheme) private var theme

    @State private var permission: NotificationPermission?
    @State private var showsPicker = false
    @State private var editingStation: StationSheetTarget?
    @State private var showsDenied = false
    @State private var showsLimit = false
    @State private var handledInitialAction = false
    @State private var pendingUndo: UndoRecord?
    @State private var undoDismissTask: Task<Void, Never>?
    @State private var taps = 0

    var body: some View {
        let alerts = environment.settings.settings.stationAlerts.filter { environment.stations[$0.stationId] != nil }
        let isFull = environment.settings.settings.stationAlerts.count >= [StationAlert].maxStations
        let suggested =
            isFull
            ? []
            : StationAlertSuggestions.stationIds(
                followed: alerts,
                plannedOriginId: environment.settings.routePlan.originId,
                plannedDestinationId: environment.settings.routePlan.destinationId,
                favorites: environment.favorites.routes,
                knownStations: environment.stations,
                limit: 5
            )
        let isAllowed = permission == .granted
        let isOff = permission != nil && !isAllowed
        let alertsPaused = !alerts.isEmpty && isOff
        let syncStatus = environment.stationAlerts.status

        List {
            // Compact 1-line status banner only when needed
            if isOff && (!alerts.isEmpty || permission == .denied) {
                Section {
                    CompactAlertStatusRow(
                        label: NativeStrings.string("stationAlerts.notificationsOff"),
                        systemImage: "bell.slash.fill",
                        isError: true,
                        actionTitle: Localized.string(
                            permission == .denied
                                ? "stationAlerts.openSettings"
                                : "stationAlerts.enableNotifications"),
                        action: permission == .denied ? NotificationPermission.openSettings : requestPermission
                    )
                    .accessibilityIdentifier("station-alerts-enable")
                }
            } else if isAllowed && syncStatus == .failed {
                Section {
                    CompactAlertStatusRow(
                        label: NativeStrings.string("stationAlerts.syncError"),
                        systemImage: "exclamationmark.triangle.fill",
                        isError: true,
                        actionTitle: Localized.string("common.tryAgain"),
                        action: {
                            taps += 1
                            environment.stationAlerts.syncNow()
                        }
                    )
                    .accessibilityIdentifier("push-sync-failed")
                }
            } else if isAllowed && syncStatus == .offline {
                Section {
                    CompactAlertStatusRow(
                        label: NativeStrings.string("stationAlerts.offline"),
                        systemImage: "wifi.slash",
                        isError: false
                    )
                    .accessibilityIdentifier("push-sync-offline")
                }
            }

            // Section 1: Your stations (always present for calm, continuous 0 <-> 1 <-> N transitions)
            Section {
                ForEach(Array(alerts.enumerated()), id: \.element.id) { index, alert in
                    followedRow(alert, index: index, paused: alertsPaused)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                removeWithUndo(alert, at: index)
                            } label: {
                                Label(Localized.string("stationAlerts.remove"), systemImage: "trash")
                            }
                        }
                }
                .onDelete { offsets in
                    deleteAtOffsets(offsets, in: alerts)
                }

                if !isFull {
                    Button {
                        taps += 1
                        showsPicker = true
                    } label: {
                        HStack(spacing: Spacing[3]) {
                            ZStack {
                                Circle()
                                    .fill(theme.colors.primary.color.opacity(0.14))
                                    .frame(width: 34, height: 34)
                                Image(systemName: "plus")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(theme.colors.primary)
                            }
                            .frame(width: 36, height: 36)
                            .accessibilityHidden(true)
                            Text(NativeStrings.string("stationAlerts.addStation"))
                                .font(.heebo(16, weight: .medium))
                                .foregroundStyle(theme.colors.primary)
                        }
                    }
                    .accessibilityIdentifier("station-alerts-select")
                }
            } header: {
                HStack {
                    Text(Localized.string("stationAlerts.stations"))
                    Spacer()
                    if alerts.count >= 2 {
                        Button(NativeStrings.string("stationAlerts.removeAll")) {
                            removeAllWithUndo()
                        }
                        .font(.heebo(13, weight: .semibold))
                        .foregroundStyle(theme.colors.error)
                        .textCase(nil)
                        .accessibilityIdentifier("station-alerts-remove-all")
                    }
                }
            } footer: {
                if isFull {
                    Text(NativeStrings.string("stationAlerts.stationLimit"))
                }
            }

            // Section 2: From your routes
            if !suggested.isEmpty {
                Section(NativeStrings.string("stationAlerts.fromYourRoutes")) {
                    ForEach(suggested, id: \.self) { stationId in
                        suggestionRow(stationId)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .animation(.snappy(duration: 0.25), value: alerts.map(\.stationId))
        .safeAreaInset(edge: .bottom) {
            if let undo = pendingUndo {
                undoBar(undo)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.22), value: pendingUndo?.id)
        .haptic(.impactLight, trigger: taps)
        .readsNotificationPermission(into: $permission)
        .notificationsDeniedAlert(isPresented: $showsDenied, title: Localized.string("stationAlerts.settingsTitle"))
        .stationLimitAlert(isPresented: $showsLimit)
        .statusNavigationBar(title: Localized.string("stationAlerts.settingsTitle"))
        .toolbar {
            if !alerts.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    EditButton()
                }
            }
            if !isFull {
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
            let currentIndex = alerts.firstIndex { $0.stationId == target.id }
            let currentAlert = currentIndex.map { alerts[$0] }
            StationAlertSheet(
                stationId: target.id,
                source: "settings",
                onOpenStationCard: {
                    editingStation = nil
                    environment.telemetry.track("station_alert_opened", ["stationId": target.id])
                    router.open(.serviceStation(stationId: target.id))
                },
                onRemove: {
                    editingStation = nil
                    if let currentAlert, let currentIndex {
                        removeWithUndo(currentAlert, at: currentIndex)
                    } else {
                        environment.unfollowStation(target.id, source: "settings")
                    }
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
        .onDisappear {
            undoDismissTask?.cancel()
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("station-notifications-hub")
    }

    // MARK: Rows

    private func followedRow(_ alert: StationAlert, index: Int, paused: Bool) -> some View {
        let title = name(alert.stationId)
        let summary = StationAlertSummary(alert: alert, language: language)
        return Button {
            taps += 1
            editingStation = StationSheetTarget(id: alert.stationId)
        } label: {
            HStack(spacing: Spacing[3]) {
                StationAlertLeadingIndicator(
                    selectedLines: summary.selectedLines,
                    isActive: true,
                    isPaused: paused
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.heebo(16, weight: .medium))
                        .foregroundStyle(theme.colors.text)
                        .lineLimit(1)
                    Text(summary.label)
                        .font(.heebo(14))
                        .foregroundStyle(theme.colors.label)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.colors.label.color.opacity(0.6))
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(summary.accessibilityText)")
        .accessibilityIdentifier("station-alert-\(alert.stationId)")
    }

    private func suggestionRow(_ stationId: String) -> some View {
        let title = name(stationId)
        return Button {
            quickAdd(stationId)
        } label: {
            HStack(spacing: Spacing[3]) {
                Text(title)
                    .font(.heebo(16))
                    .foregroundStyle(theme.colors.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(theme.colors.primary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Localized.string("common.add")), \(title)")
        .accessibilityIdentifier("station-alert-suggested-\(stationId)")
    }

    private func undoBar(_ undo: UndoRecord) -> some View {
        HStack(spacing: Spacing[3]) {
            Text(undo.message)
                .font(.heebo(15, weight: .medium))
                .foregroundStyle(theme.colors.text)
                .lineLimit(1)
            Spacer()
            Button(NativeStrings.string("stationAlerts.undo")) {
                taps += 1
                undoDismissTask?.cancel()
                pendingUndo = nil
                undo.restore()
            }
            .font(.heebo(15, weight: .semibold))
            .foregroundStyle(theme.colors.link)
        }
        .padding(.horizontal, Spacing[4])
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, Spacing[4])
        .padding(.bottom, Spacing[2])
        .accessibilityIdentifier("station-alerts-undo-bar")
    }

    // MARK: Actions

    private func name(_ stationId: String) -> String { environment.stations[stationId]?.name(in: language) ?? "" }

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

    private func removeWithUndo(_ alert: StationAlert, at index: Int) {
        let stationName = name(alert.stationId)
        taps += 1
        environment.unfollowStation(alert.stationId, source: "settings")
        showUndo(
            message: NativeStrings.string("stationAlerts.removedStation", stationName),
            restore: { environment.restoreStationAlert(alert, at: index, source: "settings") }
        )
    }

    private func deleteAtOffsets(_ offsets: IndexSet, in alerts: [StationAlert]) {
        let removed = offsets.compactMap { index -> (StationAlert, Int)? in
            alerts.indices.contains(index) ? (alerts[index], index) : nil
        }
        guard !removed.isEmpty else { return }
        if removed.count == 1, let (alert, index) = removed.first {
            removeWithUndo(alert, at: index)
        } else {
            for (alert, _) in removed {
                environment.unfollowStation(alert.stationId, source: "settings")
            }
            showUndo(
                message: NativeStrings.string("stationAlerts.removedAll"),
                restore: { environment.restoreStationAlerts(removed.map(\.0), source: "settings") }
            )
        }
    }

    private func removeAllWithUndo() {
        // The whole persisted list, stations this build doesn't know included, so Undo brings all of them back
        let alerts = environment.settings.settings.stationAlerts
        taps += 1
        environment.unfollowAllStations(source: "settings")
        showUndo(
            message: NativeStrings.string("stationAlerts.removedAll"),
            restore: { environment.restoreStationAlerts(alerts, source: "settings") }
        )
    }

    private func showUndo(message: String, restore: @escaping () -> Void) {
        undoDismissTask?.cancel()
        let record = UndoRecord(message: message, restore: restore)
        pendingUndo = record
        undoDismissTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            if pendingUndo?.id == record.id { pendingUndo = nil }
        }
    }
}

private struct StationSheetTarget: Identifiable {
    let id: String
}

private struct UndoRecord: Identifiable {
    let id = UUID()
    let message: String
    let restore: () -> Void
}

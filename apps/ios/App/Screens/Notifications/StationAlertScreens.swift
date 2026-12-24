import BetterRailKit
import BetterRailUI
import SwiftUI

/// Modal sheet for picking stations using native `List(.insetGrouped)` + `.searchable`: frozen "From your routes"
/// quick-pick section above alphabetical "All stations", with crisp text-first rows and checkmarks.
struct AddStationsSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appLanguage) private var language
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var searchTerm = ""
    @State private var routeStationIds: [String]?
    @State private var showsDenied = false
    @State private var showsLimit = false
    @State private var taps = 0

    var body: some View {
        let followed = Set(environment.settings.settings.stationAlerts.map(\.stationId))
        let trimmed = searchTerm.trimmingCharacters(in: .whitespaces)
        let isSearching = !trimmed.isEmpty
        let routeStations = (routeStationIds ?? []).compactMap { environment.stations[$0] }
        let routeIdSet = Set(routeStations.map(\.id))
        let filteredStations = stations(matching: trimmed)

        NavigationStack {
            List {
                if isSearching {
                    if filteredStations.isEmpty {
                        Text(NativeStrings.string("stationAlerts.noMatchingStations"))
                            .font(.heebo(16))
                            .foregroundStyle(theme.colors.label)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .listRowBackground(Color.clear)
                    } else {
                        ForEach(filteredStations) { station in
                            pickerRow(station: station, isSelected: followed.contains(station.id))
                        }
                    }
                } else {
                    if !routeStations.isEmpty {
                        Section(NativeStrings.string("stationAlerts.fromYourRoutes")) {
                            ForEach(routeStations) { station in
                                pickerRow(station: station, isSelected: followed.contains(station.id))
                            }
                        }
                    }
                    Section(NativeStrings.string("stationAlerts.allStations")) {
                        ForEach(filteredStations.filter { !routeIdSet.contains($0.id) }) { station in
                            pickerRow(station: station, isSelected: followed.contains(station.id))
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollDismissesKeyboard(.immediately)
            .searchable(
                text: $searchTerm,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Localized.string("selectStation.placeholder")
            )
            .statusNavigationBar(title: Localized.string("stationAlerts.selectStations"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(Localized.string("common.done")) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("station-alerts-done")
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .haptic(.impactLight, trigger: taps)
        .notificationsDeniedAlert(isPresented: $showsDenied, title: Localized.string("stationAlerts.settingsTitle"))
        .stationLimitAlert(isPresented: $showsLimit)
        .onAppear {
            if routeStationIds == nil {
                routeStationIds = StationAlertSuggestions.stationIds(
                    followed: [],
                    plannedOriginId: environment.settings.routePlan.originId,
                    plannedDestinationId: environment.settings.routePlan.destinationId,
                    favorites: environment.favorites.routes,
                    knownStations: environment.stations
                )
            }
        }
    }

    private func stations(matching term: String) -> [Station] {
        if !term.isEmpty { return StationSearch.current.search(term) }
        return environment.stations.all.sorted {
            $0.name(in: language).compare($1.name(in: language), locale: language.locale) == .orderedAscending
        }
    }

    private func pickerRow(station: Station, isSelected: Bool) -> some View {
        let title = station.name(in: language)
        return Button {
            toggle(station.id, isFollowed: isSelected)
        } label: {
            HStack(spacing: Spacing[3]) {
                Text(title)
                    .font(.heebo(16, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(theme.colors.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(theme.colors.primary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("station-alert-option-\(station.id)")
    }

    private func toggle(_ stationId: String, isFollowed: Bool) {
        taps += 1
        if isFollowed {
            environment.unfollowStation(stationId, source: "select_stations")
            return
        }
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

/// Reusable modal sheet built with native SwiftUI `Form`: lines checklist (hidden for 1-line stations),
/// segmented schedule picker, optional Station details link, and direct `Remove` action.
struct StationAlertSheet: View {
    let stationId: String
    var source = "settings"
    /// Provided when opened from the Hub so the rider can jump to the station's status & hours card
    var onOpenStationCard: (() -> Void)?
    /// Optional custom removal callback (e.g., Hub supplies undo-backed removal)
    var onRemove: (() -> Void)?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appLanguage) private var language
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var permission: NotificationPermission?
    @State private var showsDenied = false
    @State private var showsLimit = false
    @State private var choices = 0
    @State private var switches = 0

    var body: some View {
        if let station = environment.stations[stationId] {
            let alert = environment.settings.settings.stationAlerts.alert(for: stationId)
            let lines = RailLines.callingOnAnyDay(at: stationId)
            let nightOnly = RailLines.callingOnlyAtNight(at: stationId)
            let isDenied = alert != nil && permission != nil && permission != .granted
            let stationName = station.name(in: language)

            NavigationStack {
                Form {
                    if isDenied {
                        Section {
                            CompactAlertStatusRow(
                                label: NativeStrings.string("stationAlerts.notificationsOff"),
                                systemImage: "bell.slash.fill",
                                isError: true,
                                actionTitle: Localized.string("stationAlerts.openSettings"),
                                action: NotificationPermission.openSettings
                            )
                        }
                    }

                    if let alert {
                        if lines.count > 1 {
                            Section(Localized.string("stationAlerts.linesHint")) {
                                AlertLineRow(
                                    label: Localized.string("stationAlerts.allLines"),
                                    color: nil,
                                    isSelected: alert.lineIds == nil,
                                    identifier: "station-alerts-all-lines"
                                ) {
                                    if alert.lineIds != nil {
                                        choices += 1
                                        environment.setStationAlertLines(nil, for: stationId)
                                    }
                                }

                                ForEach(lines) { line in
                                    AlertLineRow(
                                        label: line.name(in: language),
                                        detail: nightOnly.contains(line.id)
                                            ? NativeStrings.string("stationAlerts.nightOnly") : nil,
                                        color: line.fill.color,
                                        isSelected: alert.lineIds?.contains(line.id) == true,
                                        identifier: "station-alerts-line-\(line.id)"
                                    ) {
                                        choices += 1
                                        environment.setStationAlertLines(
                                            StationAlert.toggle(line.id, in: alert.lineIds, of: lines.map(\.id)),
                                            for: stationId
                                        )
                                    }
                                }
                            }
                            .accessibilityIdentifier("station-alerts-lines")
                        }

                        Section(NativeStrings.string("stationAlerts.travelDays")) {
                            let current = StationAlertDaySchedule(dayTypes: alert.dayTypes)
                            let selection = Binding<StationAlertDaySchedule>(
                                get: { current },
                                set: { next in
                                    if next.dayTypes != alert.dayTypes {
                                        choices += 1
                                        environment.setStationAlertDays(next.dayTypes, for: stationId)
                                    }
                                }
                            )
                            Picker(NativeStrings.string("stationAlerts.travelDays"), selection: selection) {
                                Text(NativeStrings.string("stationAlerts.everyDay")).tag(StationAlertDaySchedule.always)
                                Text(Localized.string("serviceStatus.dayType.weekday")).tag(StationAlertDaySchedule.weekday)
                                Text(Localized.string("serviceStatus.dayType.weekend")).tag(StationAlertDaySchedule.weekend)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        }
                        .accessibilityIdentifier("station-alerts-days")

                        Section {
                            if let onOpenStationCard {
                                Button(action: onOpenStationCard) {
                                    HStack(spacing: Spacing[3]) {
                                        Label(Localized.string("stationAlerts.openStationCard"), systemImage: "tram")
                                            .foregroundStyle(theme.colors.text)
                                        Spacer()
                                        Image(systemName: "chevron.forward")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(theme.colors.label.color.opacity(0.6))
                                            .accessibilityHidden(true)
                                    }
                                }
                                .accessibilityIdentifier("station-alert-open-card")
                            }

                            Button(role: .destructive) {
                                switches += 1
                                if let onRemove {
                                    onRemove()
                                } else {
                                    environment.unfollowStation(stationId, source: source)
                                    dismiss()
                                }
                            } label: {
                                Label(Localized.string("stationAlerts.remove"), systemImage: "trash")
                            }
                            .accessibilityIdentifier("station-alert-remove")
                        }
                    } else {
                        Section {
                            Button(Localized.string("stationAlerts.toggle")) {
                                Task {
                                    let result = await environment.followStation(stationId, source: source)
                                    permission = await NotificationPermission.current()
                                    switch result {
                                    case .followed: switches += 1
                                    case .notificationsOff: showsDenied = true
                                    case .full: showsLimit = true
                                    }
                                }
                            }
                            .accessibilityIdentifier("station-alert-sheet-enable")
                        }
                    }
                }
                .navigationTitle(stationName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(Localized.string("common.done")) {
                            dismiss()
                        }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("station-alert-sheet-done")
                    }
                }
            }
            .presentationDetents(lines.count > 4 ? [.large] : [.medium, .large])
            .presentationDragIndicator(.visible)
            .haptic(.selection, trigger: choices)
            .haptic(.impactLight, trigger: switches)
            .readsNotificationPermission(into: $permission)
            .notificationsDeniedAlert(isPresented: $showsDenied, title: Localized.string("stationAlerts.cardTitle"))
            .stationLimitAlert(isPresented: $showsLimit)
            .dynamicTypeSize(...Typography.maxDynamicTypeSize)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("station-alert-sheet")
        }
    }
}

/// One selectable row in the lines checklist: the line's color bar, its name, and a trailing checkmark when chosen.
private struct AlertLineRow: View {
    let label: String
    /// A quiet line under the name
    var detail: String?
    var color: Color?
    let isSelected: Bool
    let identifier: String
    let action: () -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing[3]) {
                if let color {
                    Capsule()
                        .fill(color)
                        .frame(width: 4, height: 20)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(label)
                        .font(.heebo(15, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(theme.colors.text)
                        .lineLimit(2)
                    if let detail {
                        Text(detail)
                            .font(.heebo(13))
                            .foregroundStyle(theme.colors.label)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.colors.primary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel([label, detail].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("\(identifier)\(isSelected ? "-selected" : "")")
    }
}

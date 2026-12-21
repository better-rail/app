import BetterRailKit
import BetterRailUI
import SwiftUI

/// Modal sheet for picking stations to follow or unfollow, with instant search and a frozen "From your routes"
/// quick-pick group at the top so tapping checks rows in place without jumping.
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
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Spacing[4]) {
                    if isSearching {
                        if filteredStations.isEmpty {
                            emptySearchState
                        } else {
                            stationGroup(title: nil, stations: filteredStations, followed: followed)
                        }
                    } else {
                        if !routeStations.isEmpty {
                            stationGroup(
                                title: NativeStrings.string("stationAlerts.fromYourRoutes"),
                                stations: routeStations,
                                followed: followed
                            )
                        }
                        stationGroup(
                            title: NativeStrings.string("stationAlerts.allStations"),
                            stations: filteredStations.filter { !routeIdSet.contains($0.id) },
                            followed: followed
                        )
                    }
                }
                .padding(.horizontal, Spacing[4])
                .padding(.vertical, Spacing[3])
            }
            .scrollDismissesKeyboard(.immediately)
            .background(theme.colors.background)
            .searchable(
                text: $searchTerm,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Localized.string("selectStation.placeholder")
            )
            .statusNavigationBar(title: Localized.string("stationAlerts.selectStations"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text(Localized.string("common.done"))
                            .fontWeight(.semibold)
                    }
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
                // Freeze route stations when opening so tapping doesn't make rows jump between sections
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

    private func stationGroup(title: String?, stations: [Station], followed: Set<String>) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(alignment: .leading, spacing: Spacing[2]) {
            if let title {
                Text(title)
                    .font(.heebo(13, weight: .semibold))
                    .foregroundStyle(theme.colors.label)
                    .padding(.horizontal, Spacing[2])
                    .accessibilityAddTraits(.isHeader)
            }
            LazyVStack(spacing: 0) {
                ForEach(Array(stations.enumerated()), id: \.element.id) { index, station in
                    if index > 0 {
                        Rectangle()
                            .fill(theme.colors.separator)
                            .frame(height: 1 / 3)
                            .padding(.leading, Spacing[4] + 38 + Spacing[3])
                            .accessibilityHidden(true)
                    }
                    pickerRow(station: station, isSelected: followed.contains(station.id))
                }
            }
            .background(theme.colors.secondaryBackground, in: shape)
            .clipShape(shape)
        }
    }

    private func pickerRow(station: Station, isSelected: Bool) -> some View {
        let title = station.name(in: language)
        return Button {
            toggle(station.id, isFollowed: isSelected)
        } label: {
            HStack(spacing: Spacing[3]) {
                StationAlertAvatar(stationId: station.id, size: 38)
                Text(title)
                    .font(.heebo(16, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(theme.colors.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ZStack {
                    if isSelected {
                        Circle()
                            .fill(theme.colors.primary)
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                    } else {
                        Circle()
                            .strokeBorder(theme.colors.separator, lineWidth: 1.5)
                    }
                }
                .frame(width: 24, height: 24)
                .animation(.snappy(duration: 0.18), value: isSelected)
                .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing[4])
            .padding(.vertical, 10)
            .frame(minHeight: 56)
            .background(isSelected ? theme.colors.primary.color.opacity(0.06) : .clear)
            .contentShape(.rect)
        }
        .buttonStyle(StatusRowButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("station-alert-option-\(station.id)")
    }

    private var emptySearchState: some View {
        VStack(spacing: Spacing[3]) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(theme.colors.label)
                .accessibilityHidden(true)
            Text(NativeStrings.string("stationAlerts.noMatchingStations"))
                .font(.heebo(16, weight: .medium))
                .foregroundStyle(theme.colors.label)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing[6])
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

/// Reusable modal sheet to customize one station's alerts (lines, days, link to station card, or turn off).
/// Opened from both the Notifications Hub and the Station Card.
struct StationAlertSheet: View {
    let stationId: String
    var source = "settings"
    /// Provided when opened from the Hub so the rider can jump to the station's status & hours card
    var onOpenStationCard: (() -> Void)?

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
            let isDenied = alert != nil && permission != nil && permission != .granted

            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing[4]) {
                        header(name: station.name(in: language))

                        if isDenied {
                            StationAlertsPausedBanner(
                                title: NativeStrings.string("stationAlerts.alertsPaused"),
                                message: Localized.string("stationAlerts.permissionDenied"),
                                buttonTitle: Localized.string("stationAlerts.openSettings"),
                                action: NotificationPermission.openSettings
                            )
                        }

                        if let alert {
                            if lines.count > 1 {
                                linesSection(alert: alert, lines: lines)
                            }
                            daysSection(alert: alert)
                            if let onOpenStationCard {
                                stationDetailsRow(action: onOpenStationCard)
                            }
                            turnOffButton
                        } else {
                            enableSection
                        }
                    }
                    .padding(.horizontal, Spacing[4])
                    .padding(.top, Spacing[2])
                    .padding(.bottom, Spacing[5])
                }
                .scrollIndicators(.hidden)
                .background(theme.colors.background)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            dismiss()
                        } label: {
                            Text(Localized.string("common.done"))
                                .fontWeight(.semibold)
                        }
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

    private func header(name: String) -> some View {
        HStack(spacing: Spacing[3]) {
            StationAlertAvatar(stationId: stationId, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.heebo(21, weight: .bold))
                    .foregroundStyle(theme.colors.text)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                Text(Localized.string("stationAlerts.cardDescription"))
                    .font(.heebo(14))
                    .foregroundStyle(theme.colors.label)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.bottom, Spacing[1])
    }

    private var enableSection: some View {
        Button {
            Task {
                let result = await environment.followStation(stationId, source: source)
                permission = await NotificationPermission.current()
                switch result {
                case .followed: switches += 1
                case .notificationsOff: showsDenied = true
                case .full: showsLimit = true
                }
            }
        } label: {
            Text(Localized.string("stationAlerts.toggle"))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.themedGlass(.primary))
        .accessibilityIdentifier("station-alert-sheet-enable")
    }

    private func linesSection(alert: StationAlert, lines: [RailLine]) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: Spacing[2]) {
            Text(Localized.string("stationAlerts.linesHint"))
                .font(.heebo(13, weight: .semibold))
                .foregroundStyle(theme.colors.label)
                .padding(.horizontal, Spacing[2])
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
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

                ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                    Rectangle()
                        .fill(theme.colors.separator)
                        .frame(height: 1 / 3)
                        .padding(.leading, index == 0 ? Spacing[4] : Spacing[4] + 4 + Spacing[3])
                        .accessibilityHidden(true)

                    AlertLineRow(
                        label: line.name(in: language),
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
            .background(theme.colors.secondaryBackground, in: shape)
            .clipShape(shape)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("station-alerts-lines")
    }

    private func daysSection(alert: StationAlert) -> some View {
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
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: Spacing[2]) {
            Text(Localized.string("stationAlerts.daysHint"))
                .font(.heebo(13, weight: .semibold))
                .foregroundStyle(theme.colors.label)
                .padding(.horizontal, Spacing[2])
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: Spacing[2]) {
                Picker(Localized.string("stationAlerts.daysHint"), selection: selection) {
                    Text(Localized.string("stationAlerts.always")).tag(StationAlertDaySchedule.always)
                    Text(Localized.string("serviceStatus.dayType.weekday")).tag(StationAlertDaySchedule.weekday)
                    Text(Localized.string("serviceStatus.dayType.weekend")).tag(StationAlertDaySchedule.weekend)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if current == .weekday {
                    Text(NativeStrings.string("stationAlerts.weekdayIncludesNight"))
                        .font(.heebo(13))
                        .foregroundStyle(theme.colors.label)
                        .padding(.horizontal, Spacing[1])
                }
            }
            .padding(Spacing[3])
            .background(theme.colors.secondaryBackground, in: shape)
            .clipShape(shape)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("station-alerts-days")
    }

    private func stationDetailsRow(action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button(action: action) {
            HStack(spacing: Spacing[3]) {
                Image(systemName: "tram")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(theme.colors.link)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(Localized.string("stationAlerts.openStationCard"))
                    .font(.heebo(16, weight: .medium))
                    .foregroundStyle(theme.colors.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.colors.label.color.opacity(0.7))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing[4])
            .padding(.vertical, 14)
            .background(theme.colors.secondaryBackground, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(StatusRowButtonStyle())
        .clipShape(shape)
        .accessibilityIdentifier("station-alert-open-card")
    }

    private var turnOffButton: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            switches += 1
            environment.unfollowStation(stationId, source: source)
            dismiss()
        } label: {
            HStack(spacing: Spacing[2]) {
                Image(systemName: "bell.slash")
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityHidden(true)
                Text(NativeStrings.string("stationAlerts.turnOffStation"))
                    .font(.heebo(16, weight: .semibold))
            }
            .foregroundStyle(theme.colors.error)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(theme.colors.error.color.opacity(0.09), in: shape)
            .contentShape(shape)
        }
        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.7))
        .accessibilityIdentifier("station-alert-turn-off")
    }
}

/// One selectable row in the lines checklist: the line's color bar, its name, and a trailing checkmark when chosen.
private struct AlertLineRow: View {
    let label: String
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
                Text(label)
                    .font(.heebo(15, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(theme.colors.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.colors.primary)
                    .opacity(isSelected ? 1 : 0)
                    .scaleEffect(isSelected ? 1 : 0.65)
                    .animation(.snappy(duration: 0.2), value: isSelected)
                    .frame(width: 20)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing[4])
            .padding(.vertical, 10)
            .frame(minHeight: 46)
            .contentShape(.rect)
        }
        .buttonStyle(StatusRowButtonStyle())
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("\(identifier)\(isSelected ? "-selected" : "")")
    }
}

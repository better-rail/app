import BetterRailKit
import BetterRailUI
import SwiftUI

/// `station-screen.tsx` over `use-station-card-status.ts`: a station's card, like a place card in Apple Maps: its
/// photo with its name and how it is doing over it, then what is wrong there, the lines calling there, following it
/// for alerts, and its entrances with their hours. Plain vertical content: the caller scrolls it. At full density the
/// header runs edge to edge and the rest keeps its own 16pt margins; the compact cut has no margins of its own.
struct StationPanel: View {
    let stationId: String
    let density: StatusDensity
    let openLine: (String) -> Void
    let openTrain: ((_ lineId: String, _ trainNumber: Int) -> Void)?
    let openUpdate: (String) -> Void

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appLanguage) private var language
    @State private var observedStatus = QueryState<ServiceStatusSnapshot>(isFetching: true)
    @State private var departures = QueryState<StationDepartures?>(isFetching: true)
    @State private var page = QueryState<StationInfo?>(isFetching: true)
    /// Read again every minute, for what is open and which trains are still to come
    @State private var now = Date.now
    @State private var showsDenied = false
    @State private var showsLimit = false
    @State private var follows = 0
    @State private var taps = 0

    init(
        stationId: String, density: StatusDensity, openTrain: ((_ lineId: String, _ trainNumber: Int) -> Void)? = nil,
        openLine: @escaping (String) -> Void, openUpdate: @escaping (String) -> Void
    ) {
        self.stationId = stationId
        self.density = density
        self.openTrain = openTrain
        self.openLine = openLine
        self.openUpdate = openUpdate
    }

    var body: some View {
        let info = Fetched(page)
        StationContent(
            stationId: stationId,
            card: StationCardStatus(
                snapshot: status.data, stationId: stationId, departures: Fetched(departures), info: info, now: now),
            info: info, snapshot: status.data, density: density,
            isFollowed: environment.settings.settings.stationAlerts.isFollowing(stationId),
            toggleFollow: toggleFollow,
            openLine: { lineId in
                taps += 1
                environment.telemetry.track("service_status_line_pressed", ["lineId": lineId, "source": "station"])
                openLine(lineId)
            },
            openTrain: openTrain.map { open in
                { lineId, trainNumber in
                    taps += 1
                    open(lineId, trainNumber)
                }
            },
            openUpdate: { id in
                taps += 1
                openUpdate(id)
            }
        )
        // A newer catalogue of lines and stations is a new picture
        .id(environment.catalogueRevision)
        .haptic(.impactLight, trigger: follows)
        .haptic(.impactLight, trigger: taps)
        .notificationsDeniedAlert(isPresented: $showsDenied, title: Localized.string("stationAlerts.cardTitle"))
        .stationLimitAlert(isPresented: $showsLimit)
        .task {
            for await state in await environment.observeServiceStatus() { observedStatus = state }
        }
        .task(id: stationId) {
            departures = QueryState(isFetching: true)
            for await state in await environment.observeDepartures(stationId: stationId) { departures = state }
        }
        .task(id: PageKey(stationId: stationId, language: language)) {
            page = QueryState(isFetching: true)
            for await state in await environment.observeStationPage(stationId: stationId, language: language) {
                page = state
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                now = .now
            }
        }
    }

    private var status: QueryState<ServiceStatusSnapshot> { observedStatus.bridged(by: environment.cachedServiceStatus) }

    private struct PageKey: Hashable {
        var stationId: String
        var language: AppLanguage
    }

    private func toggleFollow() {
        if environment.settings.settings.stationAlerts.isFollowing(stationId) {
            follows += 1
            environment.unfollowStation(stationId, source: "station_bell")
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
}

extension EnvironmentValues {
    /// Scrolls the caller's scroll view to one of the panel's sections (`StationSection.id`): set by a caller whose
    /// scroll view can, so the header's pills take the card to their sections as in RN
    @Entry var showStationSection: ((StationSection) -> Void)?
}

/// The sections of the card the header's pills and bell take it to
enum StationSection: String, Hashable {
    case disruptions, entrances, alerts

    /// The section's id in the caller's scroll view
    var scrollID: String { "station-section-\(rawValue)" }
}

/// The station's card, from what was fetched about it
struct StationContent: View {
    let stationId: String
    let card: StationCardStatus
    /// The station's page from Israel Railways
    let info: Fetched<StationInfo>
    /// For the line each disruption is on
    var snapshot: ServiceStatusSnapshot?
    var density = StatusDensity.full
    var isFollowed = false
    /// The compact card's bell
    var toggleFollow: () -> Void = {}
    var openLine: (String) -> Void = { _ in }
    var openTrain: ((_ lineId: String, _ trainNumber: Int) -> Void)?
    var openUpdate: (String) -> Void = { _ in }

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.showStationSection) private var showSection

    private var text: ServiceStatusText {
        ServiceStatusText(language: language, stations: (try? Stations.current.get()) ?? Stations([]))
    }

    private var announced: StationUpdates {
        StationUpdates(stationId, updates: snapshot?.updates, notices: info.value?.notices ?? [])
    }

    var body: some View {
        let station = (try? Stations.current.get())?[stationId]
        // RN draws nothing for a station it doesn't know
        if let station {
            Group {
                if density == .full { full(station) } else { compact(station) }
            }
            .dynamicTypeSize(...Typography.maxDynamicTypeSize)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("station-sheet")
        }
    }

    // MARK: Full

    private func full(_ station: Station) -> some View {
        let palette = StatusPalette(theme: theme, density: .full)
        let announced = announced
        return VStack(spacing: 0) {
            StationPanelHeader(
                stationId: stationId, name: station.name(in: language), card: card, text: text,
                onShowStatus: { showSection?(.disruptions) },
                onShowOpen: { showSection?(.entrances) })
            VStack(alignment: .leading, spacing: Spacing[5]) {
                if let closed = info.value?.closed { closedCard(closed, palette: palette) }

                if !card.status.disruptions.isEmpty {
                    section(Localized.string("serviceStatus.station.disruptions"), id: .disruptions) {
                        DisruptionCards(
                            disruptions: card.status.disruptions, lineId: lineId(of:), onSelectTrain: openTrain)
                    }
                }

                if !announced.updates.isEmpty {
                    section(Localized.string("serviceStatus.updates.tab")) {
                        ServiceUpdateRows(updates: announced.updates, text: text, open: openUpdate)
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("station-updates")
                    }
                }

                if !card.status.runningLines.isEmpty {
                    section(Localized.string("serviceStatus.station.linesHere")) { linesCard(palette: palette) }
                }

                if !announced.notices.isEmpty {
                    section(Localized.string("serviceStatus.station.notices")) {
                        ForEach(announced.notices, id: \.id) { noticeCard($0, palette: palette) }
                    }
                }

                section(Localized.string("stationAlerts.cardTitle"), id: .alerts) {
                    StationAlertsCard(stationId: stationId)
                }

                switch info {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity)
                case .unavailable:
                    Text(Localized.string("serviceStatus.station.infoUnavailable"))
                        .font(.heebo(15))
                        .foregroundStyle(palette.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .loaded(let info):
                    if !info.entrances.isEmpty {
                        section(Localized.string("serviceStatus.station.entrances"), id: .entrances) {
                            ForEach(info.entrances) { EntranceCard(entrance: $0, clock: card.clock) }
                        }
                    }
                }

                if let info = info.value {
                    information(info, palette: palette)
                    if let link = URL(string: info.link) {
                        Button {
                            InAppBrowser.open(link)
                        } label: {
                            HStack(spacing: Spacing[3]) {
                                Image(systemName: "safari")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(theme.colors.link)
                                    .frame(width: 24)
                                    .accessibilityHidden(true)
                                Text(NativeStrings.string("station.railwaysSite"))
                                    .font(.heebo(16))
                                    .foregroundStyle(palette.text)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, Spacing[4])
                            .padding(.vertical, Spacing[2])
                            .frame(minHeight: 50)
                            .contentShape(.rect)
                        }
                        .buttonStyle(StatusRowButtonStyle())
                        .background(palette.card, in: .rect(cornerRadius: 14, style: .continuous))
                        .clipShape(.rect(cornerRadius: 14, style: .continuous))
                        .accessibilityAddTraits(.isLink)
                        .accessibilityIdentifier("station-page-link")
                    }
                }
            }
            .padding(Spacing[4])
        }
        .frame(maxWidth: .infinity)
    }

    private func section(_ title: String, id: StationSection? = nil, @ViewBuilder content: () -> some View)
        -> some View
    {
        VStack(alignment: .leading, spacing: Spacing[3]) {
            StatusSectionTitle(text: title)
            content()
        }
        .id(id?.scrollID ?? "station-section-\(title)")
    }

    /// The line a disruption of the station's is on, for the picture of where it is
    private func lineId(of disruption: Disruption) -> String? {
        snapshot?.lines.first { $0.disruptions.contains(disruption) }?.lineId
    }

    private func closedCard(_ closed: StationInfo.Closure, palette: StatusPalette) -> some View {
        VStack(alignment: .leading, spacing: Spacing[2]) {
            Text(Localized.string("serviceStatus.station.stationClosed"))
                .font(.heebo(17, weight: .bold))
                .foregroundStyle(theme.colors.error)
            if let until = closed.until, let date = StationInfoDates.date(until) {
                Text(
                    Localized.string(
                        "serviceStatus.station.stationClosedUntil", StationInfoDates.dayAndMonth(date, language: language)))
                    .font(.heebo(15))
                    .foregroundStyle(palette.text)
            }
            if let text = closed.text, !text.isEmpty {
                Text(text).font(.heebo(15)).foregroundStyle(palette.text)
            }
        }
        .statusCard(palette)
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.colors.error, lineWidth: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("station-closed")
    }

    /// A notice from the station's page. Its date is left off: the page keeps it from the notice's first posting,
    /// long stale.
    private func noticeCard(_ notice: StationNotice, palette: StatusPalette) -> some View {
        VStack(alignment: .leading, spacing: Spacing[2]) {
            if !notice.header.isEmpty {
                Text(notice.header).font(.heebo(16, weight: .semibold)).foregroundStyle(palette.text)
            }
            if !notice.content.isEmpty {
                Text(notice.content).font(.heebo(15)).foregroundStyle(palette.secondary)
            }
        }
        .multilineTextAlignment(.leading)
        .statusCard(palette)
        .accessibilityElement(children: .combine)
    }

    /// Parking, as label and value rows
    @ViewBuilder private func information(_ info: StationInfo, palette: StatusPalette) -> some View {
        let rows = [
            ("parking", info.parking.car), ("parkingCost", info.parking.carCost), ("bikeParking", info.parking.bike),
            ("bikeParkingCost", info.parking.bikeCost),
        ].compactMap { key, value in value.flatMap { $0.isEmpty ? nil : (key: key, value: $0) } }
        if !rows.isEmpty {
            section(Localized.string("serviceStatus.station.information")) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.key) { index, row in
                        if index > 0 {
                            Rectangle().fill(palette.separator).frame(height: 1 / 3).padding(.vertical, Spacing[2])
                        }
                        HStack(alignment: .firstTextBaseline, spacing: Spacing[3]) {
                            Text(Localized.string("serviceStatus.station.\(row.key)"))
                                .foregroundStyle(palette.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(row.value)
                                .foregroundStyle(palette.text)
                                .multilineTextAlignment(.trailing)
                        }
                        .font(.heebo(14))
                        .accessibilityElement(children: .combine)
                    }
                }
                .statusCard(palette)
            }
        }
    }

    // MARK: Lines

    /// The lines calling at the station around now, each with how it is running. A line is its colour
    /// and its name; a tap opens its page.
    private func linesCard(palette: StatusPalette) -> some View {
        let lines = card.status.runningLines
        return VStack(spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                Button {
                    openLine(line.line.id)
                } label: {
                    HStack(spacing: Spacing[3]) {
                        Capsule().fill(line.line.fill).frame(width: 5, height: density == .full ? 30 : 24)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(line.line.name(in: language))
                                .font(.heebo(density == .full ? 16 : 15, weight: .semibold))
                                .foregroundStyle(palette.text)
                                .lineLimit(2)
                            Text(line.status.map(text.lineLevels) ?? text.levelLabel(line.level))
                                .font(.heebo(14, weight: .medium))
                                .foregroundStyle(line.level.ink)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, density == .full ? Spacing[4] : Spacing[3])
                    .padding(.vertical, Spacing[2])
                    .frame(minHeight: density == .full ? 50 : 44)
                    .contentShape(.rect)
                }
                .buttonStyle(StatusRowButtonStyle())
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("station-line-row")
                if index < lines.count - 1 {
                    Rectangle().fill(palette.separator).frame(height: 1 / 3)
                        .padding(.leading, (density == .full ? Spacing[4] : Spacing[3]) + 5 + Spacing[3])
                }
            }
        }
        .frame(maxWidth: .infinity)
        .background(palette.card, in: .rect(cornerRadius: 14, style: .continuous))
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("station-lines")
    }

    // MARK: Compact

    /// The glanceable cut: the name with the bell, how the station is doing and whether it is open, its lines, and
    /// what is wrong there in a line each
    private func compact(_ station: Station) -> some View {
        let palette = StatusPalette(theme: theme, density: .compact)
        let text = text
        return VStack(alignment: .leading, spacing: Spacing[3]) {
            HStack(alignment: .top, spacing: Spacing[2]) {
                Text(station.name(in: language))
                    .font(.heebo(19, weight: .bold))
                    .foregroundStyle(palette.text)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                Button(action: toggleFollow) {
                    Image(systemName: isFollowed ? "bell.fill" : "bell")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isFollowed ? Color.white : palette.text)
                        .frame(width: 32, height: 32)
                        .background(isFollowed ? Color.blue : palette.chip, in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(PressedOpacityButtonStyle(opacity: 0.7))
                .accessibilityLabel(Localized.string("stationAlerts.toggle"))
                .accessibilityAddTraits(isFollowed ? [.isSelected] : [])
                .accessibilityIdentifier(isFollowed ? "station-bell-on" : "station-bell-off")
            }
            WrappingRow(spacing: Spacing[2]) {
                StationStatusPill(card: card, text: text, style: .plain(palette))
                StationOpenPill(card: card, text: text, style: .plain(palette))
            }
            if info.value?.closed != nil {
                Text(Localized.string("serviceStatus.station.stationClosed"))
                    .font(.heebo(14, weight: .bold))
                    .foregroundStyle(theme.colors.error)
            }
            if !card.status.runningLines.isEmpty { linesCard(palette: palette) }
            ForEach(card.status.disruptions) { disruption in
                DisruptionCard(disruption: disruption, density: .compact, showsAlternatives: false)
            }
            let updates = announced.updates
            if !updates.isEmpty { ServiceUpdateRows(updates: updates, text: text, density: .compact, open: openUpdate) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The dates on a station's page, which the server sends as ISO instants
enum StationInfoDates {
    static func date(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: .iso8601) { return date }
        return IsraelTime.date(fromAPI: text)
    }

    /// "Sun, 23 Aug" (date-fns `EEE, d MMM`), on Israel's calendar
    static func dayAndMonth(_ date: Date, language: AppLanguage) -> String {
        var style = Date.FormatStyle(locale: language.locale, timeZone: IsraelTime.calendar.timeZone)
        style = style.weekday(.abbreviated).day().month(.abbreviated)
        return date.formatted(style)
    }
}

#if DEBUG
#Preview("Station") {
    ScrollView {
        StationContent(
            stationId: "3700", card: StatusFixtures.card("3700"), info: .loaded(StatusFixtures.stationInfo),
            snapshot: StatusFixtures.snapshot)
    }
    .background(AppTheme.default.colors.background)
    .ignoresSafeArea(edges: .top)
    .appLanguage(.english)
}

#Preview("Station, no page, Hebrew") {
    ScrollView {
        StationContent(
            stationId: "5800", card: StatusFixtures.card("5800", info: .unavailable), info: .unavailable,
            snapshot: StatusFixtures.snapshot, isFollowed: true)
    }
    .background(AppTheme.default.colors.background)
    .appLanguage(.hebrew)
}

#Preview("Station, compact") {
    StationContent(
        stationId: "5800", card: StatusFixtures.card("5800"), info: .loaded(StatusFixtures.stationInfo),
        snapshot: StatusFixtures.snapshot, density: .compact, isFollowed: true
    )
    .padding(Spacing[4])
    .frame(width: 290)
    .background(.regularMaterial)
    .appLanguage(.english)
}
#endif

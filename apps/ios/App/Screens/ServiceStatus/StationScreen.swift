import BetterRailKit
import BetterRailUI
import MapKit
import SwiftUI

/// The sections of a station's card the header's pills and bell take it to (`StationSection`)
enum StationSection: Hashable {
    case disruptions, entrances, alerts
}

/// Everything a station's card shows about how the station is doing right now (`use-station-card-status.ts`): its
/// headline, its page from Israel Railways and whether it's open. Shared by the header and the details.
struct StationCardStatus {
    var snapshot: ServiceStatusSnapshot?
    var info: QueryState<StationInfo?>
    var status: StationStatus
    var kind: StationStatusKind?
    /// Israel's wall clock now
    var clock: WallClock
    /// nil while the page loads
    var openState: OpenState?

    init(
        stationId: String, dayType: DayType, snapshot: QueryState<ServiceStatusSnapshot>,
        info: QueryState<StationInfo?>, departures: QueryState<StationDepartures?>, now: Date
    ) {
        self.snapshot = snapshot.data
        self.info = info
        // RN's `data`: undefined while loading; nil once it failed or there's none
        let loadedDepartures: Loadable<StationDepartures?> =
            if let data = departures.data { .loaded(data) } else if departures.isError { .loaded(nil) } else { .loading }
        status = StationStatusLogic.stationStatus(
            snapshot.data, stationId: stationId, dayType: dayType, departures: loadedDepartures, now: now)
        let page = info.data ?? nil
        kind = StationStatusLogic.kind(status, stationClosed: page?.closed != nil)
        clock = WallClock(now)
        if let page {
            openState = StationHoursLogic.openState(page.entrances, at: clock)
        } else if info.data == nil, !info.isError {
            openState = nil
        } else {
            openState = .unknown
        }
    }
}

/// `station-screen.tsx`: a station's card on a sheet, like a place card in Apple Maps: its photo with its name and how
/// it's doing over it, then what's wrong there and its entrances with their hours. Opened from a station on a route,
/// from a line's stations and from a tapped station alert.
struct StationScreen: View {
    let stationId: String

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot = QueryState<ServiceStatusSnapshot>()
    @State private var info = QueryState<StationInfo?>()
    @State private var departures = QueryState<StationDepartures?>()
    @State private var now = Date.now

    var body: some View {
        if environment.stations[stationId] != nil {
            // The timetable the station's status is worked out from: today's, unless no line calls today
            let dayType = environment.railLines.dayType(forStation: stationId)
            let card = StationCardStatus(
                stationId: stationId, dayType: dayType, snapshot: snapshot, info: info, departures: departures,
                now: now)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        StationCardHeader(
                            stationId: stationId, card: card,
                            isFollowed: environment.settings.settings.stationAlerts.alert(for: stationId) != nil,
                            onClose: { dismiss() },
                            onShowAlerts: { withAnimation { proxy.scrollTo(StationSection.alerts, anchor: .top) } },
                            onShowSection: { section in withAnimation { proxy.scrollTo(section, anchor: .top) } })
                        StationDetails(stationId: stationId, card: card)
                            .padding(Spacing[4])
                            .padding(.bottom, Spacing[5])
                    }
                }
                .scrollIndicators(.hidden)
                .ignoresSafeArea(edges: .top)
            }
            .modifier(ServiceStatusBackground())
            .task { for await state in await environment.observeServiceStatus() { snapshot = state } }
            .task { for await state in await environment.observeStationInfo(stationId) { info = state } }
            .task { for await state in await environment.observeStationDepartures(stationId) { departures = state } }
            // Re-read at the start of every minute, so "until 22:30" stays true while the card sits open (`useNow`)
            .task {
                while !Task.isCancelled {
                    let seconds = 60 - Date.now.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                    try? await Task.sleep(for: .seconds(seconds))
                    now = .now
                }
            }
            .accessibilityIdentifier("station-sheet")
        }
    }
}

// MARK: Header

/// `station-header.tsx`: the station's photo across the sheet, its name over it, and two pills saying how it's doing
/// and whether it's open. The bell (lit while the station is followed) and the close button float over the top corner.
private struct StationCardHeader: View {
    let stationId: String
    let card: StationCardStatus
    let isFollowed: Bool
    let onClose: () -> Void
    let onShowAlerts: () -> Void
    let onShowSection: (StationSection) -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @State private var width: CGFloat = 0

    static let plainHeight: CGFloat = 200

    /// The photo's own proportions across the sheet, within reason
    private var height: CGFloat {
        guard let size = StationPhotos.uiImage(for: stationId)?.size, size.width > 0, width > 0 else {
            return Self.plainHeight
        }
        return min(300, max(180, (width * size.height / size.width).rounded()))
    }

    var body: some View {
        let overPhoto = StationPhotos.image(for: stationId) != nil
        ZStack(alignment: .bottomLeading) {
            if overPhoto {
                StationPhoto(stationId: stationId)
                LinearGradient(
                    colors: [.black.opacity(0.05), .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
            }
            VStack(alignment: .leading, spacing: Spacing[2]) {
                Text(StatusText.stationName(stationId))
                    .font(.heebo(26, weight: .bold))
                    .foregroundStyle(overPhoto ? Color.white : theme.colors.text.color)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: Spacing[2]) {
                    statusPill(overPhoto: overPhoto)
                    openPill(overPhoto: overPhoto)
                }
            }
            .padding(Spacing[4])
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipped()
        .overlay(alignment: .topTrailing) {
            HStack(spacing: Spacing[2]) {
                roundButton(
                    label: Localized.string("stationAlerts.cardTitle"), symbol: isFollowed ? "bell.fill" : "bell",
                    selected: isFollowed, overPhoto: overPhoto, action: onShowAlerts
                )
                .accessibilityIdentifier(isFollowed ? "station-bell-on" : "station-bell-off")
                roundButton(
                    label: Localized.string("common.close"), symbol: "xmark", selected: false, overPhoto: overPhoto,
                    action: onClose
                )
                .accessibilityIdentifier("station-close")
            }
            .padding(Spacing[3])
            .padding(.top, Spacing[2])
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityIdentifier("station-header")
    }

    /// A round control over the photo: glass, dark over a photo, filled in blue while the station is followed
    private func roundButton(
        label: String, symbol: String, selected: Bool, overPhoto: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(overPhoto || selected ? Color.white : theme.colors.text.color)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .glassEffect(selected ? .regular.tint(.blue).interactive() : .regular.interactive(), in: .circle)
        .environment(\.colorScheme, overPhoto || selected ? .dark : colorScheme)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// How the station is doing: "Good service", "Delays · Minor delays", "Closed"
    private func statusPill(overPhoto: Bool) -> some View {
        let kind = card.kind
        let label = kind.map { Localized.string("serviceStatus.station.kinds.\($0.rawValue)") } ?? "…"
        let detail = (kind == .delays || kind == .cancellations) ? card.status.level.map(StatusText.levelLabel) : nil
        // On the darkened photo the brighter (dark-mode) colour reads best
        let dot = kind == nil ? Color(white: 0.68) : StatusColors.fill(kind).color(for: overPhoto ? .dark : .light)
        return pill(
            heading: Localized.string("serviceStatus.station.status"), dot: dot,
            text: detail.map { "\(label) · \($0)" } ?? label, overPhoto: overPhoto
        ) { onShowSection(.disruptions) }
        .accessibilityIdentifier(kind.map { "station-kind-\($0.rawValue)" } ?? "station-kind-loading")
    }

    /// Open or closed, and until or from when
    private func openPill(overPhoto: Bool) -> some View {
        let heading = Localized.string("serviceStatus.station.openNow")
        let grey = Color(white: 0.68)
        let text: String
        let dot: Color
        switch card.openState {
        case nil, .unknown?:
            text = card.openState == nil ? "…" : "–"
            dot = grey
        case .open?, .closed?:
            let isOpen = if case .open? = card.openState { true } else { false }
            let word = Localized.string(isOpen ? "serviceStatus.station.open" : "serviceStatus.station.closedNow")
            let detail = card.openState.flatMap { StatusText.openStateDetail($0, today: card.clock.day) }
            text = detail.map { "\(word) · \($0)" } ?? word
            dot = isOpen ? Color(red: 0x4C / 255, green: 0xD9 / 255, blue: 0x64 / 255) : grey
        }
        return pill(heading: heading, dot: dot, text: text, overPhoto: overPhoto) { onShowSection(.entrances) }
            .accessibilityIdentifier("station-tile-open")
    }

    /// A dot in a colour and a few words, on a glass pill
    private func pill(heading: String, dot: Color, text: String, overPhoto: Bool, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle().fill(dot).frame(width: 8, height: 8)
                Text(text)
                    .font(.heebo(14, weight: .medium))
                    .foregroundStyle(overPhoto ? Color.white : theme.colors.text.color)
                    .lineLimit(1)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
            }
            .padding(.horizontal, Spacing[3])
            .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .environment(\.colorScheme, overPhoto ? .dark : colorScheme)
        .accessibilityLabel(Text(verbatim: "\(heading): \(text)"))
    }
}

// MARK: Details

/// `station-details.tsx`: what's wrong at the station, its notices, being told about it, each entrance with its hours
/// and facilities, where it is, and the rest of the station's page.
private struct StationDetails: View {
    let stationId: String
    let card: StationCardStatus

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appTheme) private var theme

    var body: some View {
        let page = card.info.data ?? nil
        VStack(alignment: .leading, spacing: Spacing[5]) {
            if let closed = page?.closed {
                VStack(alignment: .leading, spacing: Spacing[1]) {
                    Text(Localized.string("serviceStatus.station.stationClosed")).font(.heebo(17, weight: .bold))
                    if let until = closed.until.flatMap(Self.date) {
                        Text(Localized.string("serviceStatus.station.stationClosedUntil", StatusText.format(until, "EEE, d MMM")))
                            .font(.heebo(15))
                    }
                    if let text = closed.text { Text(text).font(.heebo(15)) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Spacing[4])
                .background(StatusColors.fill(.noService).color.opacity(0.16), in: .rect(cornerRadius: 14))
                .accessibilityIdentifier("station-closed")
            }

            if !card.status.disruptions.isEmpty {
                section(Localized.string("serviceStatus.station.disruptions")) {
                    ForEach(card.status.disruptions, id: \.self) { disruption in
                        // The line it's on, for the picture of where it is
                        DisruptionCard(
                            disruption: disruption,
                            lineId: card.snapshot?.lines.first { $0.disruptions.contains(disruption) }?.lineId)
                    }
                }
                .id(StationSection.disruptions)
            }

            if let notices = page?.notices, !notices.isEmpty {
                section(Localized.string("serviceStatus.station.notices")) {
                    // Their date is left off: the page keeps it from the notice's first posting, long stale
                    ForEach(notices) { notice in
                        VStack(alignment: .leading, spacing: Spacing[1]) {
                            if !notice.header.isEmpty { Text(notice.header).font(.heebo(16, weight: .semibold)) }
                            if !notice.content.isEmpty {
                                Text(notice.content).font(.heebo(15)).foregroundStyle(theme.colors.label)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Spacing[4])
                        .background(theme.colors.tertiaryBackground, in: .rect(cornerRadius: 14, style: .continuous))
                    }
                }
            }

            section(Localized.string("stationAlerts.cardTitle")) {
                StationAlertsCard(stationId: stationId)
            }
            .id(StationSection.alerts)

            if card.info.isInitialLoading {
                ProgressView().tint(.gray).frame(maxWidth: .infinity)
            } else if card.info.isError, card.info.data == nil {
                Text(Localized.string("serviceStatus.station.infoUnavailable")).font(.heebo(15))
                    .foregroundStyle(theme.colors.label)
            }

            if let entrances = page?.entrances, !entrances.isEmpty {
                section(Localized.string("serviceStatus.station.entrances")) {
                    ForEach(entrances) { EntranceCard(entrance: $0, clock: card.clock) }
                }
                .id(StationSection.entrances)
            }

            if let station = environment.stations[stationId] {
                section(Localized.string("serviceStatus.station.location")) {
                    StationMapBox(
                        name: StatusText.stationName(stationId), lat: station.lat, lon: station.lon,
                        entrances: page?.entrances ?? [])
                }
            }

            if let page {
                information(page)
                linkRow(Localized.string("serviceStatus.station.moreInfo")) { InAppBrowser.open(page.link) }
                    .accessibilityIdentifier("station-page-link")
            }
        }
        .accessibilityIdentifier("station-details")
    }

    /// An ISO date ("2026-10-01" or a full timestamp)
    private static func date(_ text: String) -> Date? {
        IsraelTime.day(fromAPI: String(text.prefix(10)))
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Spacing[3]) {
            Text(title).font(.heebo(20, weight: .bold)).foregroundStyle(theme.colors.text)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    /// Parking, as label/value rows
    @ViewBuilder private func information(_ page: StationInfo) -> some View {
        let rows = [
            ("parking", page.parking.car), ("parkingCost", page.parking.carCost), ("bikeParking", page.parking.bike),
            ("bikeParkingCost", page.parking.bikeCost),
        ].compactMap { key, value in value.map { (key, $0) } }
        if !rows.isEmpty {
            section(Localized.string("serviceStatus.station.information")) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Localized.string("serviceStatus.station.\(row.0)")).font(.heebo(14))
                                .foregroundStyle(theme.colors.label)
                            Text(row.1).font(.heebo(14))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Spacing[3])
                        .overlay(alignment: .top) { if index > 0 { Divider() } }
                    }
                }
                .background(theme.colors.tertiaryBackground, in: .rect(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private func linkRow(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.heebo(16, weight: .semibold)).foregroundStyle(theme.colors.link)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isLink)
    }
}

/// `entrance-card.tsx`: one entrance: whether it's open and until when, the gates' hours with today's row picked out,
/// and what's there. The ticket office's and customer-service desk's hours are left off.
struct EntranceCard: View {
    let entrance: StationEntrance
    /// Israel's wall clock now
    let clock: WallClock

    @Environment(\.appTheme) private var theme

    var body: some View {
        let rows = StationHoursLogic.hours(of: entrance, kind: .entrance)
        let state = StationHoursLogic.openState([entrance], at: clock)
        let badge = StationHoursLogic.badge(state, at: clock)
        VStack(alignment: .leading, spacing: Spacing[2]) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing[2]) {
                Text(entrance.name).font(.heebo(17, weight: .semibold))
                Spacer(minLength: 0)
                if let badge { badgeLabel(badge, state: state) }
            }
            if let address = entrance.address, address != entrance.name {
                Text(address).font(.heebo(14)).foregroundStyle(theme.colors.label)
            }
            if !rows.isEmpty {
                VStack(spacing: 4) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        let today = row.days.contains(clock.day)
                        HStack {
                            Text(StationHoursLogic.dayRangeLabel(row.days, dayName: StatusText.dayName))
                            Spacer(minLength: Spacing[2])
                            Text(Self.hoursLabel(row))
                        }
                        .font(.heebo(14, weight: today ? .semibold : .regular))
                        .foregroundStyle(today ? theme.colors.text : theme.colors.label)
                    }
                }
            }
            if let elevators = entrance.inactiveElevators {
                Text(verbatim: "\(Localized.string("serviceStatus.station.elevatorsOut")): \(elevators)")
                    .font(.heebo(14)).foregroundStyle(StatusColors.ink(.minorDelays))
            }
            if !entrance.services.isEmpty {
                FlowLayout(spacing: Spacing[1]) {
                    ForEach(entrance.services, id: \.self) { service in
                        Text(service)
                            .font(.heebo(13))
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                            .padding(.horizontal, Spacing[2])
                            .padding(.vertical, 3)
                            .background(theme.colors.background, in: .capsule)
                    }
                }
            }
        }
        .padding(Spacing[4])
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.colors.tertiaryBackground, in: .rect(cornerRadius: 14, style: .continuous))
        .accessibilityIdentifier("station-entrance-\(entrance.id)")
    }

    /// Open (green), closing soon (orange) or closed (red), as a dot and a few words
    private func badgeLabel(_ badge: OpenBadge, state: OpenState) -> some View {
        let level: ServiceStatusLevel =
            switch badge {
            case .open: .goodService
            case .closingSoon: .minorDelays
            case .closed: .severeDelays
            }
        return HStack(spacing: 4) {
            Circle().fill(StatusColors.fill(level)).frame(width: 7, height: 7)
            Text(Self.badgeText(badge, detail: StatusText.openStateDetail(state, today: clock.day)))
                .font(.heebo(13, weight: .medium))
                .foregroundStyle(StatusColors.ink(level))
                .lineLimit(1)
        }
        .accessibilityIdentifier("station-entrance-badge-\(badge.rawValue)")
    }

    /// "Open until 22:30", "Closing soon", "Closed · opens 05:00", or the badge's word alone (`openBadgeText`)
    static func badgeText(_ badge: OpenBadge, detail: String?) -> String {
        let key =
            switch badge {
            case .open: "serviceStatus.station.openNow"
            case .closingSoon: "serviceStatus.station.closingSoon"
            case .closed: "serviceStatus.station.closedNow"
            }
        let word = Localized.string(key)
        guard let detail else { return word }
        switch badge {
        case .open: return "\(Localized.string("serviceStatus.station.open")) \(detail)"
        case .closed: return "\(word) · \(detail)"
        case .closingSoon: return word
        }
    }

    /// "05:00–22:30" (kept left-to-right in a right-to-left sentence), "24 hours", or "Closed", with the page's note
    static func hoursLabel(_ row: StationHours) -> String {
        let label =
            if row.allDay {
                Localized.string("serviceStatus.station.allDay")
            } else if row.closed {
                Localized.string("serviceStatus.station.closed")
            } else {
                "\u{2066}\(row.opens ?? "")–\(row.closes ?? "")\u{2069}"
            }
        return row.note.map { "\(label) · \($0)" } ?? label
    }
}

/// `station-map.tsx`: a map box on the station, the station pinned and its entrances marked; a tap opens Maps
private struct StationMapBox: View {
    let name: String
    let lat: Double
    let lon: Double
    let entrances: [StationEntrance]

    var body: some View {
        let center = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        Button(action: openInMaps) {
            Map(
                initialPosition: .region(
                    MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008))),
                interactionModes: []
            ) {
                ForEach(entrances.filter { $0.location != nil }) { entrance in
                    let location = entrance.location ?? GeoPoint(lat: lat, lon: lon)
                    Annotation("", coordinate: CLLocationCoordinate2D(latitude: location.lat, longitude: location.lon)) {
                        Circle().fill(.white).stroke(.blue, lineWidth: 2).frame(width: 10, height: 10)
                    }
                }
                Annotation(name, coordinate: center) {
                    Circle().fill(.blue).stroke(.white, lineWidth: 3).frame(width: 18, height: 18).shadow(radius: 2)
                }
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            // The box is one button: the map itself takes no touches
            .allowsHitTesting(false)
            .frame(height: 160)
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .overlay(alignment: .topTrailing) {
                Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(6)
                    .background(.regularMaterial, in: .rect(cornerRadius: 8))
                    .padding(Spacing[2])
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Localized.string("serviceStatus.station.openInMaps"))
        .accessibilityIdentifier("station-map")
    }

    /// `openInMaps`: Apple Maps on the station, or its web page when the app can't open
    private func openInMaps() {
        let label = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        guard let app = URL(string: "maps://?q=\(label)&ll=\(lat),\(lon)"),
            let web = URL(string: "https://maps.apple.com/?q=\(label)&ll=\(lat),\(lon)")
        else { return }
        Task {
            if await !UIApplication.shared.open(app) { await UIApplication.shared.open(web) }
        }
    }
}

/// Wraps its subviews onto as many rows as they need, like RN's `flexWrap`
struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: subviews, width: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(for: subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(for subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}

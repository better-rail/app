import BetterRailKit
import BetterRailUI
import SwiftUI

/// The route list itself (`route-list-screen.tsx`'s `LegendList`): a day's date header, then its routes, later days'
/// headers pinned while their routes scroll under them, and the "next day" footer. It opens on the route closest to
/// the requested time, re-anchors there when the filters change, and offers the hour index. Each run of another
/// station's night trains (`RouteList.groupAlternatives`) shares one card under a banner naming the station.
struct RouteListView: View {
    let data: [RouteListItem]
    /// The picked stations, for the night trains' banners and labels
    let originId: String
    let destinationId: String
    let stations: Stations
    /// The requested time and how it was asked for
    let time: Date
    let dateType: DateType
    let showTrainInfo: Bool
    let hideSlowTrains: Bool
    let maxChanges: Int?
    let hourIndexEnabled: Bool
    let showsDashedLines: Bool
    /// The day whose header shows a spinner
    let loadingDay: Date?
    let footer: RouteListFooter
    let row: (RouteItem) -> RouteRowState
    let onOpen: (RouteItem) -> Void
    let onAddToCalendar: (RouteItem) -> Void
    let onShare: (RouteItem) -> Void
    /// The day at the top of the list changed (nil before any shows)
    var onTopDayChange: (Date?) -> Void = { _ in }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        GeometryReader { geometry in
            RouteListScroller(
                list: self, viewportHeight: geometry.size.height, fontScale: Typography.fontScale(dynamicTypeSize))
        }
        // The list starts over when the card height changes, so rows are measured again (RN's `key`)
        .id(showTrainInfo)
    }
}

/// What a card shows besides its route
struct RouteRowState {
    var isActiveRide = false
    var voucherLabel: String?
    var isSelected = false
}

/// `DateScroll`: the day after the last one loaded
struct RouteListFooter {
    var day: Date
    var isLoading: Bool
    var isDisabled: Bool
    var action: () -> Void
}

/// RN's fixed row heights, which the list scrolls by
private struct RowMetrics {
    var fontScale: CGFloat
    var showTrainInfo: Bool

    /// `RESULT_DATE_CARD_HEIGHT`: text scaling caps at 1.3
    var dateHeader: CGFloat { (Spacing[2] * 2 + 24 * min(fontScale, 1.3)).rounded() }

    /// The card and the 12pt under it (`RouteCard` sizes the card the same way)
    func route(_ route: RouteItem) -> CGFloat {
        card(route) + Spacing[3]
    }

    private func card(_ route: RouteItem) -> CGFloat {
        (showTrainInfo && !route.trains.isEmpty ? 95 : 75) + (fontScale > 1.1 ? 10 : 0)
    }

    /// A row's height, for placing it under a pinned header. A night trains' banner wraps with its text, so its
    /// height is an estimate.
    func height(of index: Int, in data: [RouteListItem]) -> CGFloat {
        switch data[index] {
        case .dateHeader: dateHeader
        case .alternativeHeader:
            Spacing[3] * 2 + (24 + 19) * min(fontScale, 1.3)
        case .route(let route) where route.alternative != nil:
            card(route) + (RouteList.endsAlternativeGroup(data, index: index) ? Spacing[3] : 0)
        case .route(let route): self.route(route)
        }
    }
}

private struct DaySection: Identifiable {
    /// A row under the day's header, and its place in the list
    struct Row: Identifiable {
        var index: Int
        var item: RouteListItem

        var id: String { item.id }
    }

    var day: Date
    var headerIndex: Int
    var isPinned: Bool
    var rows: [Row]

    var id: String { RouteListItem.dateHeader(day).id }
}

private struct RouteListScroller: View {
    let list: RouteListView
    let viewportHeight: CGFloat

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var position: ScrollPosition
    /// The first rows at least half visible
    @State private var topIndex: Int?
    @State private var now = Date.now
    @State private var appeared = false
    /// The list may still be put on its opening train: until it is there, or the rider's first touch
    @State private var isOpening = true
    @State private var openingRow = OpeningRow()

    /// Where the row the list opens on is, from the list's top. Not observed: it changes with every scroll.
    @MainActor
    private final class OpeningRow {
        var top: CGFloat?
    }

    init(list: RouteListView, viewportHeight: CGFloat, fontScale: CGFloat) {
        self.list = list
        self.viewportHeight = viewportHeight
        // Opens on the closest train in the first frame, so no rows draw at the top first
        let metrics = RowMetrics(fontScale: fontScale, showTrainInfo: list.showTrainInfo)
        let target = RouteList.initialScrollIndex(list.data, time: list.time, dateType: list.dateType)
        let initial = Self.target(
            for: target, in: list.data, time: list.time, metrics: metrics, viewportHeight: viewportHeight)
        _position = State(
            initialValue: initial.map { ScrollPosition(id: $0.id, anchor: $0.anchor) }
                ?? ScrollPosition(idType: String.self))
    }

    private var metrics: RowMetrics {
        RowMetrics(fontScale: Typography.fontScale(dynamicTypeSize), showTrainInfo: list.showTrainInfo)
    }

    private var today: Date { IsraelTime.calendar.startOfDay(for: now) }
    private var searchedDay: Date { IsraelTime.calendar.startOfDay(for: list.time) }

    private var sections: [DaySection] {
        var sections: [DaySection] = []
        for (index, item) in list.data.enumerated() {
            switch item {
            case .dateHeader(let day):
                sections.append(
                    DaySection(
                        day: day, headerIndex: index, isPinned: Self.isPinned(day, today: today, time: list.time),
                        rows: []))
            case .route, .alternativeHeader:
                // organize() always starts with a header; a route before one is never expected
                if sections.isEmpty { continue }
                sections[sections.count - 1].rows.append(DaySection.Row(index: index, item: item))
            }
        }
        return sections
    }

    /// Later days pin their date over the list; today's and the evening before's scroll away
    private static func isPinned(_ day: Date, today: Date, time: Date) -> Bool {
        day != IsraelTime.calendar.startOfDay(for: today) && day >= IsraelTime.calendar.startOfDay(for: time)
    }

    // MARK: Hour index

    /// The day at the top of the list; never the evening before, which isn't indexed
    private var topDay: Date? {
        if let topIndex, list.data.indices.contains(topIndex), let day = Self.day(at: topIndex, in: list.data) {
            if day >= searchedDay { return day }
        }
        return list.data.lazy.compactMap { item -> Date? in
            if case .dateHeader(let day) = item, day >= searchedDay { return day }
            return nil
        }.first
    }

    private var topHour: Int {
        guard let topIndex else { return -1 }
        let route = list.data[topIndex...].lazy.compactMap(\.route).first
        guard let departure = route?.departureTime, departure >= searchedDay else { return -1 }
        return IsraelTime.calendar.component(.hour, from: departure)
    }

    private var hourEntries: [HourIndexEntry] {
        RouteList.hourIndex(list.data, day: topDay)
    }

    private var showsHourIndex: Bool {
        list.hourIndexEnabled && hourEntries.count >= 4
            && Typography.fontScale(dynamicTypeSize) <= HourIndexBar.maxFontScale
    }

    // MARK: Body

    var body: some View {
        let showsHourIndex = showsHourIndex
        let openingId = openingTarget?.id
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                // Keyed by date, so a section isn't a String scroll target itself
                ForEach(sections, id: \.day) { section in
                    Section {
                        if !section.isPinned { dateHeader(section.day).reportsTop(section.id == openingId, report).id(section.id) }
                        ForEach(section.rows) { row in
                            switch row.item {
                            case .route(let route):
                                if route.alternative != nil {
                                    let isFirst: Bool =
                                        if row.index > 0, case .alternativeHeader = list.data[row.index - 1] {
                                            true
                                        } else {
                                            false
                                        }
                                    routeRow(route)
                                        .alternativeRunTrain(
                                            isFirst: isFirst,
                                            isLast: RouteList.endsAlternativeGroup(list.data, index: row.index)
                                        )
                                        .reportsTop(row.id == openingId, report)
                                        .id(row.id)
                                } else {
                                    routeRow(route).padding(.bottom, Spacing[3])
                                        .reportsTop(row.id == openingId, report)
                                        .id(row.id)
                                }
                            case .alternativeHeader(let stations, _):
                                alternativeHeader(stations).reportsTop(row.id == openingId, report).id(row.id)
                            case .dateHeader:
                                EmptyView()
                            }
                        }
                    } header: {
                        if section.isPinned { dateHeader(section.day) }
                    }
                }
                footer
            }
            .scrollTargetLayout()
            .padding(.top, Spacing[4])
            .padding(.leading, Spacing[3])
            .padding(.trailing, showsHourIndex ? Spacing[5] + Spacing[1] : Spacing[3])
            .padding(.bottom, endRoom)
        }
        .scrollPosition($position)
        .onScrollPhaseChange { _, phase in
            if phase == .tracking || phase == .interacting { isOpening = false }
        }
        // The native scroll indicator would sit on top of the hour index
        .scrollIndicators(showsHourIndex ? .hidden : .automatic)
        // The top row is the first one in full view, below a pinned date header (RN counts rows half visible)
        .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.9) { ids in
            let indices = Dictionary(list.data.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
            topIndex = ids.compactMap { indices[$0] }.min()
        }
        .overlay(alignment: .trailing) {
            if showsHourIndex {
                HourIndexBar(entries: hourEntries, topHour: topHour) { entry in
                    isOpening = false
                    // Keeps the date header (and a night trains' banner) in view when jumping to the first train of
                    // the day (or of the run)
                    scroll(to: RouteList.scrollAnchor(list.data, index: entry.index), animated: false)
                }
            }
        }
        .onChange(of: FilterKey(hideSlowTrains: list.hideSlowTrains, maxChanges: list.maxChanges)) {
            // The list stays mounted across filter changes, so it re-anchors on the closest train itself
            let target = RouteList.initialScrollIndex(list.data, time: list.time, dateType: list.dateType)
            if let target { scroll(to: target, animated: true) }
        }
        .onAppear {
            // The initial position doesn't always stick when the list replaces another one, so apply it again, once:
            // coming back from route details keeps where the rider scrolled
            guard !appeared else { return }
            appeared = true
            scrollToOpeningTrain()
        }
        .task { await settleOnOpeningTrain() }
        .onChange(of: topDay, initial: true) { list.onTopDayChange(topDay) }
        .task {
            // Departed trains grey out on their own (RN re-renders on every refetch)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = .now
            }
        }
    }

    private var openingTarget: (id: String, anchor: UnitPoint)? {
        Self.target(
            for: RouteList.initialScrollIndex(list.data, time: list.time, dateType: list.dateType), in: list.data,
            time: list.time, metrics: metrics, viewportHeight: viewportHeight)
    }

    /// Room under the opening train so it can sit at the top when the rows after it don't fill the list. Without it
    /// the list stops short of that train, and asking again every frame makes the whole list jump.
    private var endRoom: CGFloat {
        guard viewportHeight > 0, let target = openingTarget,
            let index = list.data.firstIndex(where: { $0.id == target.id })
        else { return 0 }
        var below = Spacing[7] + Spacing[3]
        for row in index..<list.data.count { below += metrics.height(of: row, in: list.data) }
        // A later day's pinned header leaves the row lower, which needs less room under it
        let pinned = target.anchor == .top ? 0 : metrics.dateHeader
        return max(0, viewportHeight - pinned - below)
    }

    private func report(top: CGFloat) { openingRow.top = top }

    private func scrollToOpeningTrain() {
        if let target = openingTarget { position.scrollTo(id: target.id, anchor: target.anchor) }
    }

    /// The rows not drawn yet count for less than they are, so at first the list can end before the opening train
    /// reaches the top. Asking again on every frame makes the list jump: the scroll moves, the short list snaps
    /// back, and the next frame asks again. This waits until the row has stopped, and asks only a few times.
    private func settleOnOpeningTrain() async {
        guard isOpening else { return }
        var last: CGFloat?
        var asks = 0
        for _ in 0..<16 {
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled, isOpening, let target = openingTarget else { break }
            // Below a later day's pinned header, or at the very top
            let want: CGFloat = target.anchor == .top ? 0 : metrics.dateHeader
            guard let got = openingRow.top else { continue }
            if abs(got - want) <= 2 { break }
            let stopped = last.map { abs(got - $0) <= 1 } ?? false
            last = got
            guard stopped, asks < 4 else { continue }
            asks += 1
            last = nil
            scrollToOpeningTrain()
        }
        isOpening = false
    }

    private func scroll(to index: Int, animated: Bool) {
        guard
            let target = Self.target(
                for: index, in: list.data, time: list.time, metrics: metrics, viewportHeight: viewportHeight)
        else { return }
        // scrollTo asks again even when the position already names this row
        if animated {
            withAnimation(.smooth) { position.scrollTo(id: target.id, anchor: target.anchor) }
        } else {
            position.scrollTo(id: target.id, anchor: target.anchor)
        }
    }

    /// The row to scroll to and its anchor. A later day pins its header over the top, so a route there (or that day's
    /// header, which isn't a scroll target while pinned) sits just below it.
    private static func target(
        for index: Int?, in data: [RouteListItem], time: Date, metrics: RowMetrics, viewportHeight: CGFloat
    ) -> (id: String, anchor: UnitPoint)? {
        guard let index, index > 0, data.indices.contains(index) else { return nil }
        let today = Date.now
        var row = index
        if case .dateHeader(let day) = data[index] {
            guard isPinned(day, today: today, time: time) else { return (data[index].id, .top) }
            // A pinned header isn't a scroll target: the day's first row goes just below it
            row = index + 1
            guard data.indices.contains(row) else { return nil }
        }
        guard let rowDay = day(at: row, in: data) else { return nil }
        guard isPinned(rowDay, today: today, time: time) else { return (data[row].id, .top) }
        return (
            data[row].id,
            anchor(below: metrics.dateHeader, row: metrics.height(of: row, in: data), in: viewportHeight)
        )
    }

    /// The anchor that puts a row's top `offset` below the viewport's: SwiftUI lines up the same unit point of both
    private static func anchor(below offset: CGFloat, row: CGFloat, in viewport: CGFloat) -> UnitPoint {
        guard viewport > row else { return .top }
        return UnitPoint(x: 0.5, y: offset / (viewport - row))
    }

    /// The day a row is on; a night trains' banner is on its first train's
    private static func day(at index: Int, in data: [RouteListItem]) -> Date? {
        switch data[index] {
        case .dateHeader(let day): return day
        case .route(let route):
            return IsraelTime.calendar.startOfDay(for: route.trains.first?.departureTime ?? route.departureTime)
        case .alternativeHeader:
            return data.indices.contains(index + 1) ? day(at: index + 1, in: data) : nil
        }
    }

    // MARK: Rows

    private func dateHeader(_ day: Date) -> some View {
        HStack(spacing: Spacing[2]) {
            Text(LocalizedDate.dayHeader(day, language: language))
                .font(theme.headingFont(size: 16, weight: .regular))
                .foregroundStyle(theme.colors.accentText)
                .accessibilityAddTraits(.isHeader)
            if list.loadingDay == day {
                ProgressView().controlSize(.small).tint(theme.colors.accentText.color)
            }
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .frame(maxWidth: .infinity)
        .frame(height: metrics.dateHeader)
        .background(theme.colors.background)
    }

    private func alternativeHeader(_ stations: AlternativeStations) -> some View {
        AlternativeRunHeader(
            texts: AlternativeRunTexts(
                stations, originId: list.originId, destinationId: list.destinationId, stations: list.stations,
                language: language))
    }

    private func routeRow(_ route: RouteItem) -> some View {
        let state = list.row(route)
        let last = route.trains.last
        return Button {
            list.onOpen(route)
        } label: {
            RouteCard(
                route: route, showTrainInfo: list.showTrainInfo, hideSlowTrains: list.hideSlowTrains,
                isActiveRide: state.isActiveRide,
                isPast: ClockFormat.isRouteInThePast(
                    arrivalTime: last?.arrivalTime ?? route.arrivalTime, delayMinutes: route.delay, now: now),
                isSelected: state.isSelected, voucherLabel: state.voucherLabel,
                showsDashedLines: list.showsDashedLines,
                isGrouped: route.alternative != nil)
        }
        .buttonStyle(.unstyled)
        .contextMenu {
            Button(Localized.string("routeDetails.addToCalendar"), systemImage: "calendar.badge.plus") {
                list.onAddToCalendar(route)
            }
            Button(NativeStrings.string("menu.share"), systemImage: "square.and.arrow.up") {
                list.onShare(route)
            }
        }
    }

    private var footer: some View {
        let footer = list.footer
        return Button(action: footer.action) {
            VStack(spacing: 0) {
                Text(LocalizedDate.dayHeader(footer.day, language: language))
                    .font(theme.headingFont(size: 16, weight: .regular))
                    .foregroundStyle(theme.colors.accentText)
                    .multilineTextAlignment(.center)
                Group {
                    if footer.isLoading {
                        ProgressView().controlSize(.small).tint(theme.colors.accentText.color)
                    } else {
                        Image(systemName: "chevron.down")
                            .resizable()
                            .scaledToFit()
                            .fontWeight(.semibold)
                            .frame(width: 15, height: 15)
                            .foregroundStyle(theme.colors.accentText)
                    }
                }
                .frame(height: 15)
            }
            .dynamicTypeSize(...Typography.maxDynamicTypeSize)
            .frame(maxWidth: .infinity)
            .frame(height: Spacing[7])
            .contentShape(.rect)
        }
        .buttonStyle(.unstyled)
        .disabled(footer.isLoading || footer.isDisabled)
        .opacity(footer.isLoading || footer.isDisabled ? 0.5 : 1)
        .padding(.bottom, Spacing[3])
    }
}

private struct FilterKey: Equatable {
    var hideSlowTrains: Bool
    var maxChanges: Int?
}

extension View {
    /// Tells where the view's top is in its scroll view, for the one row asked about
    fileprivate func reportsTop(_ isReporting: Bool, _ report: @escaping (CGFloat) -> Void) -> some View {
        onGeometryChange(for: CGFloat?.self) { isReporting ? $0.frame(in: .scrollView).minY : nil } action: {
            if let top = $0 { report(top) }
        }
    }
}

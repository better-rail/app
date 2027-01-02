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
    /// The cards have room for their dashed lines (the list still drops them when one card is crowded)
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
        // Worked out here, when the screen hands over the rows, so that scrolling them looks things up instead
        let index = RouteListIndex(data)
        let openingIndex = RouteList.initialScrollIndex(data, time: time, dateType: dateType)
        GeometryReader { geometry in
            RouteListScroller(
                list: self, index: index, openingIndex: openingIndex, viewportHeight: geometry.size.height,
                fontScale: Typography.fontScale(dynamicTypeSize))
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

/// The first row in full view, which changes with every row scrolled past the top. Nothing observes the row itself:
/// the list is drawn again when the day at the top changes, and the hour index when the hour does.
@MainActor
@Observable
private final class TopRow {
    /// Past the end for one update when a filter shortens the list
    @ObservationIgnored private(set) var index: Int?
    private(set) var dayChanges = 0
    private(set) var hourChanges = 0

    func move(to index: Int?, changesDay: Bool, changesHour: Bool) {
        self.index = index
        if changesDay { dayChanges += 1 }
        if changesDay || changesHour { hourChanges += 1 }
    }
}

/// Where the list is scrolled to. SwiftUI writes the row at the top here as the list scrolls: were it the view's state,
/// or observed, the rows would be drawn again at every one. So nothing watches it, and the view counts the times it
/// scrolls the list itself (`scrollRequests`).
@MainActor
private final class ListPosition {
    var position: ScrollPosition

    init(_ position: ScrollPosition) { self.position = position }
}

private struct RouteListScroller: View {
    let list: RouteListView
    /// Of `list.data`
    let index: RouteListIndex
    /// The row the list opens on: the train closest to the requested time, with the headers above it
    let openingIndex: Int?
    let viewportHeight: CGFloat

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var scroll: ListPosition
    @State private var scrollRequests = 0
    @State private var top = TopRow()
    @State private var now = Date.now
    @State private var appeared = false
    /// The list may still be put on its opening train: until it is there, or the rider's first touch
    @State private var isOpening = true
    @State private var openingRow = OpeningRow()

    /// Where the row the list opens on is, from the list's top, and whether the list is scrolled to its end. Not
    /// observed: they change with every scroll.
    @MainActor
    private final class OpeningRow {
        var top: CGFloat?
        var isListAtEnd = false
    }

    init(list: RouteListView, index: RouteListIndex, openingIndex: Int?, viewportHeight: CGFloat, fontScale: CGFloat) {
        self.list = list
        self.index = index
        self.openingIndex = openingIndex
        self.viewportHeight = viewportHeight
        // Opens on the closest train in the first frame, so no rows draw at the top first
        let metrics = RowMetrics(fontScale: fontScale, showTrainInfo: list.showTrainInfo)
        let initial = Self.target(
            for: openingIndex, in: index, time: list.time, metrics: metrics, viewportHeight: viewportHeight)
        _scroll = State(
            initialValue: ListPosition(
                initial.map { ScrollPosition(id: $0.id, anchor: $0.anchor) } ?? ScrollPosition(idType: String.self)))
    }

    private var metrics: RowMetrics {
        RowMetrics(fontScale: Typography.fontScale(dynamicTypeSize), showTrainInfo: list.showTrainInfo)
    }

    private var today: Date { IsraelTime.calendar.startOfDay(for: now) }
    private var searchedDay: Date { IsraelTime.calendar.startOfDay(for: list.time) }

    /// Later days pin their date over the list; today's and the evening before's scroll away
    private static func isPinned(_ day: Date, today: Date, time: Date) -> Bool {
        day != IsraelTime.calendar.startOfDay(for: today) && day >= IsraelTime.calendar.startOfDay(for: time)
    }

    // MARK: Hour index

    /// The day at the top of the list; never the evening before, which isn't indexed. `dayChanges` tells of the rows
    /// that change it, so the list isn't drawn again for the others.
    private var topDay: Date? {
        _ = top.dayChanges
        return index.topDay(topIndex: top.index, from: searchedDay)
    }

    private func showsHourIndex(on day: Date?) -> Bool {
        list.hourIndexEnabled && index.hourIndex(day: day).count >= 4
            && Typography.fontScale(dynamicTypeSize) <= HourIndexBar.maxFontScale
    }

    /// The first row in full view changed. Only a new day or hour at the top draws anything again.
    private func topRowChanged(to topIndex: Int?) {
        let old = top.index
        guard topIndex != old else { return }
        let searchedDay = searchedDay
        // Both against the rows as they are now: the list was drawn from them with the old top row
        let day = { (row: Int?) in index.topDay(topIndex: row, from: searchedDay) }
        let hour = { (row: Int?) in index.topHour(topIndex: row, from: searchedDay) }
        top.move(to: topIndex, changesDay: day(topIndex) != day(old), changesHour: hour(topIndex) != hour(old))
    }

    // MARK: Body

    var body: some View {
        let topDay = self.topDay
        let showsHourIndex = self.showsHourIndex(on: topDay)
        let openingId = openingTarget?.id
        let today = self.today
        // One card without room for them takes them off every card
        let showsDashedLines =
            list.showsDashedLines
            && RouteList.showsDashedLines(list.data, hideSlowTrains: list.hideSlowTrains) { $0.currentDelay(at: now) }
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                // Keyed by date, so a section isn't a String scroll target itself
                ForEach(index.sections, id: \.day) { section in
                    let isPinned = Self.isPinned(section.day, today: today, time: list.time)
                    Section {
                        if !isPinned {
                            dateHeader(section.day, isPinned: false).reportsTop(section.id == openingId, report)
                                .id(section.id)
                        }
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
                                    routeRow(route, showsDashedLines: showsDashedLines)
                                        .alternativeRunTrain(
                                            isFirst: isFirst,
                                            isLast: RouteList.endsAlternativeGroup(list.data, index: row.index)
                                        )
                                        .reportsTop(row.id == openingId, report)
                                        .id(row.id)
                                } else {
                                    routeRow(route, showsDashedLines: showsDashedLines).padding(.bottom, Spacing[3])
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
                        if isPinned { dateHeader(section.day, isPinned: true) }
                    }
                }
                footer
            }
            .scrollTargetLayout()
            .padding(.top, Spacing[4])
            .padding(.leading, Spacing[3])
            .padding(.trailing, showsHourIndex ? Spacing[5] + Spacing[1] : Spacing[3])
        }
        .scrollPosition(position)
        .onScrollPhaseChange { _, phase in
            if phase == .tracking || phase == .interacting { isOpening = false }
        }
        // The end counts from the last row, not from the bottom inset under it: `scrollTo` stops short of the inset
        .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY >= $0.contentSize.height - 2 } action: {
            openingRow.isListAtEnd = $1
        }
        // The native scroll indicator would sit on top of the hour index
        .scrollIndicators(showsHourIndex ? .hidden : .automatic)
        // The top row is the first one in full view, below a pinned date header (RN counts rows half visible)
        .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.9) { ids in
            topRowChanged(to: index.topIndex(of: ids))
        }
        .overlay(alignment: .trailing) {
            if showsHourIndex {
                RouteListHourIndex(top: top, index: index, searchedDay: searchedDay) { entry in
                    isOpening = false
                    // Keeps the date header (and a night trains' banner) in view when jumping to the first train of
                    // the day (or of the run)
                    scroll(to: RouteList.scrollAnchor(list.data, index: entry.index), animated: false)
                }
            }
        }
        .onChange(of: FilterKey(hideSlowTrains: list.hideSlowTrains, maxChanges: list.maxChanges)) {
            // The list stays mounted across filter changes, so it re-anchors on the closest train itself
            if let openingIndex { scroll(to: openingIndex, animated: true) }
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
        Self.target(for: openingIndex, in: index, time: list.time, metrics: metrics, viewportHeight: viewportHeight)
    }

    private func report(top: CGFloat) { openingRow.top = top }

    /// For the scroll view. Reading `scrollRequests` draws the list again when it's scrolled from here, with a binding
    /// that holds the new position.
    private var position: Binding<ScrollPosition> {
        _ = scrollRequests
        return Binding(get: { scroll.position }, set: { scroll.position = $0 })
    }

    private func scrollTo(_ target: (id: String, anchor: UnitPoint)) {
        // scrollTo asks again even when the position already names this row
        scroll.position.scrollTo(id: target.id, anchor: target.anchor)
        scrollRequests += 1
    }

    private func scrollToOpeningTrain() {
        if let target = openingTarget { scrollTo(target) }
    }

    /// The rows not drawn yet count for less than they are, so at first the list can end before the opening train
    /// reaches the top, and stops there with the train far down it. Asking again while it is being laid out does
    /// nothing, so this looks where the train got to over the list's first second, and asks until it is there. One of
    /// the day's last trains never gets there, as the list ends first: asking at the end only makes the list jump.
    private func settleOnOpeningTrain() async {
        guard isOpening else { return }
        for _ in 0..<60 {
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled, isOpening, let target = openingTarget else { break }
            // Below a later day's pinned header, or at the very top
            let top = target.anchor == .top ? 0 : metrics.dateHeader
            let isBelow = (openingRow.top ?? .infinity) > top + 2
            let isAbove = (openingRow.top ?? .infinity) < top - 2
            if isAbove || (isBelow && !openingRow.isListAtEnd) { scrollTo(target) }
        }
        isOpening = false
    }

    private func scroll(to row: Int, animated: Bool) {
        guard
            let target = Self.target(
                for: row, in: index, time: list.time, metrics: metrics, viewportHeight: viewportHeight)
        else { return }
        if animated {
            withAnimation(.smooth) { scrollTo(target) }
        } else {
            scrollTo(target)
        }
    }

    /// The row to scroll to and its anchor. A later day pins its header over the top, so a route there (or that day's
    /// header, which isn't a scroll target while pinned) sits just below it.
    private static func target(
        for row: Int?, in index: RouteListIndex, time: Date, metrics: RowMetrics, viewportHeight: CGFloat
    ) -> (id: String, anchor: UnitPoint)? {
        let data = index.data
        guard var row, row > 0, data.indices.contains(row) else { return nil }
        let today = Date.now
        if case .dateHeader(let day) = data[row] {
            guard isPinned(day, today: today, time: time) else { return (data[row].id, .top) }
            // A pinned header isn't a scroll target: the day's first row goes just below it
            row += 1
            guard data.indices.contains(row) else { return nil }
        }
        guard let rowDay = index.day(at: row) else { return nil }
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

    // MARK: Rows

    /// A pinned date covers the cards that scroll under it; one that scrolls with them lets the theme's background
    /// art show through
    private func dateHeader(_ day: Date, isPinned: Bool) -> some View {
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
        .background(isPinned ? theme.colors.background : theme.colors.transparent)
    }

    private func alternativeHeader(_ stations: AlternativeStations) -> some View {
        AlternativeRunHeader(
            texts: AlternativeRunTexts(
                stations, originId: list.originId, destinationId: list.destinationId, stations: list.stations,
                language: language))
    }

    private func routeRow(_ route: RouteItem, showsDashedLines: Bool) -> some View {
        let state = list.row(route)
        return Button {
            list.onOpen(route)
        } label: {
            RouteCard(
                route: route, showTrainInfo: list.showTrainInfo, hideSlowTrains: list.hideSlowTrains,
                isActiveRide: state.isActiveRide,
                isPast: route.isInThePast(now: now), delay: route.currentDelay(at: now),
                isSelected: state.isSelected, voucherLabel: state.voucherLabel,
                showsDashedLines: showsDashedLines,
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

/// The hour index over the list. A view of its own, so a new hour at the top draws it and not the rows.
private struct RouteListHourIndex: View {
    let top: TopRow
    let index: RouteListIndex
    let searchedDay: Date
    let onSelect: (HourIndexEntry) -> Void

    var body: some View {
        _ = top.hourChanges
        let day = index.topDay(topIndex: top.index, from: searchedDay)
        return HourIndexBar(
            entries: index.hourIndex(day: day), topHour: index.topHour(topIndex: top.index, from: searchedDay) ?? -1,
            onSelect: onSelect)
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

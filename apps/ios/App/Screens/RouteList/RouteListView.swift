import BetterRailKit
import BetterRailUI
import SwiftUI

/// The route list itself (`route-list-screen.tsx`'s `LegendList`): a day's date header, then its routes, later days'
/// headers pinned while their routes scroll under them, and the "next day" footer. It opens on the route closest to
/// the requested time, re-anchors there when the filters change, and offers the hour index.
struct RouteListView: View {
    let data: [RouteListItem]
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
    /// Opens Delay Notifications for the route's first train
    var onDelayGuard: (RouteItem) -> Void = { _ in }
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
        let card: CGFloat = (showTrainInfo && !route.trains.isEmpty ? 95 : 75) + (fontScale > 1.1 ? 10 : 0)
        return card + Spacing[3]
    }
}

private struct DaySection: Identifiable {
    var day: Date
    var headerIndex: Int
    var isPinned: Bool
    var routes: [RouteItem]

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
                        routes: []))
            case .route(let route):
                // organize() always starts with a header; a route before one is never expected
                if sections.isEmpty { continue }
                sections[sections.count - 1].routes.append(route)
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
        if let topIndex, list.data.indices.contains(topIndex) {
            let day = Self.day(of: list.data[topIndex])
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
        var entries: [HourIndexEntry] = []
        var day: Date?
        let target = topDay
        for (index, item) in list.data.enumerated() {
            switch item {
            case .dateHeader(let header): day = header
            case .route(let route):
                guard day == target else { continue }
                let hour = IsraelTime.calendar.component(.hour, from: route.departureTime)
                if entries.last?.hour != hour { entries.append(HourIndexEntry(hour: hour, index: index)) }
            }
        }
        return entries
    }

    private var showsHourIndex: Bool {
        list.hourIndexEnabled && hourEntries.count >= 4
            && Typography.fontScale(dynamicTypeSize) <= HourIndexBar.maxFontScale
    }

    // MARK: Body

    var body: some View {
        let showsHourIndex = showsHourIndex
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                // Keyed by date, so a section isn't a String scroll target itself
                ForEach(sections, id: \.day) { section in
                    Section {
                        if !section.isPinned { dateHeader(section.day).id(section.id) }
                        ForEach(section.routes) { route in
                            routeRow(route).id(route.id)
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
        }
        .scrollPosition($position)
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
                    // Keeps the date header in view when jumping to the first train of the day
                    let target =
                        if entry.index > 0, case .dateHeader = list.data[entry.index - 1] { entry.index - 1 } else {
                            entry.index
                        }
                    scroll(to: target, animated: false)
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
            if let target = RouteList.initialScrollIndex(list.data, time: list.time, dateType: list.dateType) {
                scroll(to: target, animated: false)
            }
        }
        .onChange(of: topDay, initial: true) { list.onTopDayChange(topDay) }
        .task {
            // Departed trains grey out on their own (RN re-renders on every refetch)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = .now
            }
        }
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
        switch data[index] {
        case .dateHeader(let day):
            guard isPinned(day, today: today, time: time) else {
                return (data[index].id, .top)
            }
            guard data.indices.contains(index + 1), case .route(let route) = data[index + 1] else { return nil }
            return (route.id, anchor(below: metrics.dateHeader, row: metrics.route(route), in: viewportHeight))
        case .route(let route):
            let day = IsraelTime.calendar.startOfDay(for: route.trains.first?.departureTime ?? route.departureTime)
            guard isPinned(day, today: today, time: time) else { return (route.id, .top) }
            return (route.id, anchor(below: metrics.dateHeader, row: metrics.route(route), in: viewportHeight))
        }
    }

    /// The anchor that puts a row's top `offset` below the viewport's: SwiftUI lines up the same unit point of both
    private static func anchor(below offset: CGFloat, row: CGFloat, in viewport: CGFloat) -> UnitPoint {
        guard viewport > row else { return .top }
        return UnitPoint(x: 0.5, y: offset / (viewport - row))
    }

    private static func day(of item: RouteListItem) -> Date {
        switch item {
        case .dateHeader(let day): day
        case .route(let route):
            IsraelTime.calendar.startOfDay(for: route.trains.first?.departureTime ?? route.departureTime)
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
                showsDashedLines: list.showsDashedLines)
        }
        .buttonStyle(.unstyled)
        .contextMenu {
            Button(Localized.string("routeDetails.addToCalendar"), systemImage: "calendar.badge.plus") {
                list.onAddToCalendar(route)
            }
            Button(NativeStrings.string("menu.share"), systemImage: "square.and.arrow.up") {
                list.onShare(route)
            }
            Button(Localized.string("delayGuard.title"), systemImage: "bell.badge") {
                list.onDelayGuard(route)
            }
        }
        .padding(.bottom, Spacing[3])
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

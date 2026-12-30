import BetterRailKit
import BetterRailUI
import SwiftUI

// What the service status panels share: the queries behind them (`use-service-status.ts`, `use-station-info.ts`), their
// colours, and the small marks RN draws in several of them.

extension AppEnvironment {
    /// The rider's lines on the timetable in force: the planned route's first, then the favourites'
    var userLineIds: [String] {
        UserLines.lineIds(plan: settings.routePlan, favorites: favorites.routes, on: .current())
    }

    /// The line a tap on a map opens, of the ones under the finger, the nearest first. Where several share the track no
    /// finger can tell them apart: another tap there goes on from the open one to the next, the rider's own before the
    /// others. Nil when there is nothing else to open.
    func lineToOpen(of there: [String], open: String?) -> String? {
        guard let open, there.contains(open) else { return there.first }
        let mine = userLineIds
        let turns = (mine + RailLines.all.map(\.id).filter { !mine.contains($0) }).filter(there.contains)
        guard let index = turns.firstIndex(of: open) else { return there.first }
        let next = turns[(index + 1) % turns.count]
        return next == open ? nil : next
    }

    /// `useServiceStatus`: the network's status, shared by every panel and the planner's glance at it
    func observeServiceStatus(_ options: QueryOptions = .serviceStatus) async -> QueryObservation<ServiceStatusSnapshot> {
        let api = ServiceStatusAPI(client: api)
        return await queryClient.observe(ServiceStatusKey(), options: options) { try await api.getServiceStatus() }
    }

    /// Asks for the status again and waits for the answer ("Try Again")
    func refetchServiceStatus() async {
        let api = ServiceStatusAPI(client: api)
        _ = try? await queryClient.fetch(ServiceStatusKey(), options: QueryOptions(staleTime: 0)) {
            try await api.getServiceStatus()
        }
    }

    /// `useStationDepartures`
    func observeDepartures(stationId: String) async -> QueryObservation<StationDepartures?> {
        let api = ServiceStatusAPI(client: api)
        return await queryClient.observe(StationDeparturesKey(stationId: stationId), options: .stationDepartures) {
            try await api.getNextTrains(stationId: stationId)
        }
    }

    /// `useStationInfo`
    func observeStationPage(stationId: String, language: AppLanguage) async -> QueryObservation<StationInfo?> {
        let api = ServiceStatusAPI(client: api)
        return await queryClient.observe(
            StationPageKey(stationId: stationId, language: language), options: .stationPage
        ) {
            try await api.getStationInfo(stationId: stationId, language: language)
        }
    }
}

/// The panels' colours. Explicit ones, never the hierarchical styles: over the map card's material, inside its scroll
/// view, `.secondary` comes out invisible.
struct StatusPalette {
    let theme: AppTheme
    let density: StatusDensity

    var text: Color { theme.colors.text.color }
    /// RN's `label`: quieter text
    var secondary: Color { theme.colors.label.color }
    /// A card on the page (`secondaryBackground`, as `listCard`); over the map card's material, a wash that works on
    /// any of them
    var card: Color { density == .full ? theme.colors.secondaryBackground.color : Color.primary.opacity(0.06) }
    /// A block set into a card (`background`)
    var inset: Color { density == .full ? theme.colors.background.color : Color.primary.opacity(0.06) }
    /// Tags and chips: a wash, to show both on a card and on the sheet's tinted glass
    var chip: Color { Color.primary.opacity(density == .full ? 0.12 : 0.09) }
    var separator: Color { theme.colors.separator.color }
}

extension View {
    /// A card of the status pages: 14pt continuous corners on the card colour
    /// - Parameter tint: over the card's colour
    func statusCard(_ palette: StatusPalette, padding: CGFloat = Spacing[4], tint: Color = .clear) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint, in: .rect(cornerRadius: 14, style: .continuous))
            .background(palette.card, in: .rect(cornerRadius: 14, style: .continuous))
    }
}

/// How the network or a line is running, for the bar to say under the page's title: the page finds it out, the bar
/// shows it
struct StatusSubtitle: Equatable {
    let level: ServiceStatusLevel
    let text: String
    /// In place of a text the bar has no room for
    var short: String?
}

struct StatusSubtitleKey: PreferenceKey {
    static let defaultValue: StatusSubtitle? = nil

    static func reduce(value: inout StatusSubtitle?, nextValue: () -> StatusSubtitle?) {
        value = value ?? nextValue()
    }
}

/// A section's heading, with a quiet word on what's in it at the other edge, or under it where they don't both fit
struct StatusHeadingRow<Heading: View>: View {
    let detail: String?
    @ViewBuilder let heading: Heading

    @Environment(\.appTheme) private var theme

    var body: some View {
        if let detail {
            let detail = Text(detail).font(.heebo(13)).foregroundStyle(theme.colors.label)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing[3]) {
                    heading
                    Spacer(minLength: 0)
                    detail
                }
                .lineLimit(1)
                VStack(alignment: .leading, spacing: 2) {
                    heading
                    detail
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            heading
        }
    }
}

extension View {
    /// A page that scrolls: on its grey, or over the map on nothing, where the sheet's own glass shows, and up to its end
    /// however low the sheet is
    func statusPage() -> some View { modifier(StatusPage()) }
}

private struct StatusPage: ViewModifier {
    @Environment(\.isOverStatusMap) private var isOverStatusMap
    @Environment(\.heightBelowSheet) private var heightBelowSheet
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        if isOverStatusMap {
            content
                .contentMargins(.bottom, heightBelowSheet)
                .containerBackground(.clear, for: .navigation)
        } else {
            content.background(theme.colors.background)
        }
    }
}

/// A section's heading on the line and station pages
struct StatusSectionTitle: View {
    let text: String
    var size: CGFloat = 19

    @Environment(\.appTheme) private var theme

    var body: some View {
        Text(text)
            .font(.heebo(size, weight: .bold))
            .foregroundStyle(theme.colors.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A line's colour, which stands for the line wherever RN draws its badge: the id is internal and never shown
struct LineColorDot: View {
    let color: Color
    var size: CGFloat = 10

    var body: some View {
        Circle().fill(color).frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// The "!" RN draws rather than types, since a glyph's metrics put it off its badge's centre
struct ExclamationMark: View {
    let color: Color
    /// The mark's height
    var size: CGFloat = 20

    var body: some View {
        VStack(spacing: size * 0.15) {
            Capsule().fill(color).frame(width: size * 0.2, height: size * 0.6)
            Circle().fill(color).frame(width: size * 0.22, height: size * 0.22)
        }
        .frame(height: size)
        .accessibilityHidden(true)
    }
}

/// A "!" on a disc over a station a disruption names, on the line's strip and on the disruption's map
struct DisruptionBadge: View {
    var size: CGFloat = 20

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        Circle()
            .fill(dark ? Color(red: 0.95, green: 0.95, blue: 0.97) : Color(red: 0.11, green: 0.11, blue: 0.12))
            .frame(width: size, height: size)
            .overlay {
                ExclamationMark(color: dark ? Color(red: 0.05, green: 0.07, blue: 0.13) : .white, size: size * 0.6)
            }
    }
}

/// `status-error.tsx`: the status couldn't be loaded, with a way to ask again.
struct StatusErrorView: View {
    var density = StatusDensity.full
    let onRetry: () -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        let compact = density == .compact
        VStack(spacing: compact ? Spacing[2] : Spacing[3]) {
            Image(systemName: "info.circle.fill")
                .resizable()
                .scaledToFit()
                .frame(width: compact ? 32 : 64, height: compact ? 32 : 64)
                .foregroundStyle(theme.colors.error)
                .accessibilityHidden(true)
            Text(Localized.string("serviceStatus.error"))
                .font(.heebo(compact ? 16 : 20, weight: .bold))
                .foregroundStyle(theme.colors.text)
                .multilineTextAlignment(.center)
            Text(Localized.string("serviceStatus.errorDescription"))
                .font(.heebo(compact ? 14 : 16))
                .foregroundStyle(theme.colors.label)
                .multilineTextAlignment(.center)
            Button(Localized.string("common.tryAgain"), action: onRetry)
                .buttonStyle(.themedGlass(.primary, size: .small))
                .padding(.top, Spacing[2])
                .accessibilityIdentifier("service-status-retry")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, compact ? Spacing[3] : Spacing[6])
        .accessibilityIdentifier("service-status-error")
    }
}

/// The spinner a panel shows until its first answer
struct StatusLoadingView: View {
    var density = StatusDensity.full

    var body: some View {
        ProgressView()
            .controlSize(density == .full ? .large : .regular)
            .frame(maxWidth: .infinity)
            .padding(.vertical, density == .full ? Spacing[6] : Spacing[3])
    }
}

/// Chips that wrap onto as many rows as they need (RN's `flexWrap`)
struct WrappingRow: Layout {
    var spacing: CGFloat = Spacing[2]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(in: proposal.width ?? .infinity, subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width.map { min($0, max(width, 0)) } ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(in: bounds.width, subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2), anchor: .topLeading,
                    proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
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

    private func rows(in width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.indices.isEmpty {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

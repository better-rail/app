import BetterRailKit
import BetterRailUI
import MapKit
import SwiftUI

/// The card over the map: a station, a line, or every line's status, each the compact cut of its service status
/// screen, which the card opens whole. A card rather than a sheet or a popover, since the map already presents the
/// app's sheet.
struct ServiceMapCardView: View {
    let card: ServiceMapCard
    let model: ServiceMapModel
    /// Moves the map to show these places
    let show: ([CLLocationCoordinate2D]) -> Void

    @Environment(Router.self) private var router
    @Environment(AppEnvironment.self) private var environment
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if model.previousCard != nil {
                    barButton("chevron.backward", label: NativeStrings.string("map.back")) { model.stepBack() }
                }
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.cardSecondary)
                    .textCase(.uppercase)
                    .lineLimit(1)
                Spacer(minLength: 0)
                barButton("arrow.up.left.and.arrow.down.right", label: NativeStrings.string("map.openFull")) {
                    environment.telemetry.track("map_card_enlarged")
                    router.open(screen)
                    // Beside the map now, not over it
                    if router.isStatusInCard { model.card = nil }
                }
                barButton("xmark", label: Localized.string("common.close")) { model.card = nil }
            }
            .padding([.horizontal, .top], 14)
            .padding(.bottom, 10)
            // As tall as what it shows, scrolling only when that's more than the map has room for
            ScrollView {
                content
                    .padding([.horizontal, .bottom], 14)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .frame(maxHeight: contentHeight)
            .scrollBounceBehavior(.basedOnSize)
            if case .station(let id) = card {
                StationPlanBar(stationId: id).padding([.horizontal, .bottom], 14).padding(.top, 10)
            }
        }
        .frame(width: 304)
        .background(.regularMaterial, in: .rect(cornerRadius: 22))
        .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
    }

    private var title: String {
        switch card {
        case .station: Localized.string("serviceStatus.station.details")
        case .line: Localized.string("serviceStatus.lineDetails")
        case .lineStatus: Localized.string("serviceStatus.title")
        }
    }

    /// The screen the card is the compact cut of
    private var screen: Route {
        switch card {
        case .station(let id): .station(stationId: String(id))
        case .line(let id): .serviceLine(lineId: id)
        case .lineStatus: .serviceStatus
        }
    }

    @ViewBuilder private var content: some View {
        switch card {
        case .station(let id):
            VStack(alignment: .leading, spacing: 14) {
                StationPanel(stationId: String(id), density: .compact, openLine: open(line:), openUpdate: open(update:))
                StationBoard(stationId: id, model: model)
            }
            // A station's own state, not the last one's
            .id(id)
        case .line(let id):
            LinePanel(lineId: id, density: .compact) { station in
                guard let station = Int(station) else { return }
                model.step(to: .station(station))
                if let coordinate = model.coordinate(ofStation: station) { show([coordinate]) }
            }
            .id(id)
        case .lineStatus:
            ServiceStatusPanel(density: .compact, openLine: open(line:), openUpdate: open(update:))
        }
    }

    private func open(line id: String) {
        // With the service status open beside the map, that is where a line goes
        if router.isStatusInCard {
            model.card = nil
            return router.showLineInCard(id)
        }
        model.step(to: .line(id))
        show(model.places(ofLine: id))
    }

    /// A change has a page to itself, in the card beside the map: there is too much to read for the one over it
    private func open(update id: String) {
        router.open(.serviceUpdate(id: id))
        if router.isStatusInCard { model.card = nil }
    }

    private func barButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.footnote.weight(.bold))
                .foregroundStyle(Color.cardSecondary)
                .frame(width: 28, height: 28)
                .background(Color.cardFill, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The capsule shown while a station is carried: where from, and where to once it's over a station
struct StationDragLabel: View {
    let drag: StationDrag

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appLanguage) private var language

    var body: some View {
        HStack(spacing: 8) {
            Text(environment.stations.name(of: drag.originId, in: language) ?? "")
            Image(systemName: "arrow.forward").font(.footnote.weight(.bold)).foregroundStyle(Color.cardSecondary)
            if let target = drag.targetId {
                Text(environment.stations.name(of: target, in: language) ?? "")
            } else {
                Text(NativeStrings.string("map.dragToStation")).foregroundStyle(Color.cardSecondary)
            }
        }
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: .capsule)
        .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
    }
}

/// How the network is running, in a word; opens every line's status
struct LineStatusChip: View {
    let status: ServiceStatusSnapshot
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            NetworkStatusLabel(status: status)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.regularMaterial, in: .capsule)
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
    }
}

/// How the network is running, in a word, with its sign: what the chips that open every line's status say. The page's
/// name while that isn't known.
struct NetworkStatusLabel: View {
    let status: ServiceStatusSnapshot?

    @Environment(\.appLanguage) private var language

    static func text(_ status: ServiceStatusSnapshot, language: AppLanguage) -> String {
        let stations = (try? Stations.current.get()) ?? Stations([])
        return ServiceStatusText(language: language, stations: stations).networkHeadline(status)
    }

    var body: some View {
        Label {
            Text(status.map { Self.text($0, language: language) } ?? Localized.string("serviceStatus.title"))
        } icon: {
            if let level = status?.headlineLevel {
                Image(systemName: icon(for: level)).foregroundStyle(level.fill.color)
            } else {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
            }
        }
        .labelIconToTitleSpacing(6)
    }

    private func icon(for level: ServiceStatusLevel) -> String {
        switch level {
        case .goodService: "checkmark.circle.fill"
        case .noService: "minus.circle.fill"
        case .unknown: "clock.fill"
        case .minorDelays, .severeDelays, .partSuspended, .suspended: "exclamationmark.triangle.fill"
        }
    }
}

// MARK: - Station

/// Sets the station as where the trip starts or ends; under the card's scrolling part, so always in reach
private struct StationPlanBar: View {
    let stationId: Int

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appTheme) private var theme

    var body: some View {
        let plan = environment.settings.routePlan
        let id = String(stationId)
        HStack(spacing: 8) {
            planButton("map.fromHere", icon: "circle", isSet: plan.originId == id) {
                setPlan(originId: id, destinationId: plan.destinationId == id ? plan.originId : plan.destinationId)
            }
            planButton("map.toHere", icon: "mappin", isSet: plan.destinationId == id) {
                setPlan(originId: plan.originId == id ? plan.destinationId : plan.originId, destinationId: id)
            }
        }
    }

    private func planButton(_ key: String, icon: String, isSet: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(NativeStrings.string(key), systemImage: isSet ? "checkmark" : icon)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .foregroundStyle(isSet ? .white : theme.colors.primary.color)
                .background(isSet ? theme.colors.primary.color : Color.cardFill, in: .capsule)
        }
        .buttonStyle(.plain)
    }

    private func setPlan(originId: String?, destinationId: String?) {
        try? environment.settings.setRoutePlan(RoutePlan(originId: originId, destinationId: destinationId))
        environment.telemetry.track("map_station_plan_set")
    }
}

/// The station's next trains by line and direction, which only the map's card shows, and how to plan from the map
private struct StationBoard: View {
    let stationId: Int
    let model: ServiceMapModel

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appLanguage) private var language
    @State private var departures: StationDepartures?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let departures, departures.lines.contains(where: { !$0.directions.isEmpty }) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(Localized.string("serviceStatus.station.nextTrains"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.cardSecondary)
                        .textCase(.uppercase)
                    ForEach(departures.lines) { line in
                        ForEach(line.directions) { direction in
                            DepartureRow(
                                color: RailLines.line(line.lineId).map { Color(hex: $0.color) } ?? .gray,
                                towards: environment.stations[direction.towardsStationId]?.shortName(in: language) ?? "",
                                trains: Array(direction.trains.prefix(3)))
                        }
                    }
                }
            }
            Text(NativeStrings.string("map.dragHint"))
                .font(.caption)
                .foregroundStyle(Color.cardSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        // The same board the station's panel reads its status from, kept fresh while the card is up. A server
        // without the route leaves the card without one.
        .task {
            for await state in await environment.observeDepartures(stationId: String(stationId)) {
                departures = state.data ?? nil
            }
        }
    }
}

private struct DepartureRow: View {
    let color: Color
    let towards: String
    let trains: [StationDepartures.Train]

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            LineSwatch(color: color)
            VStack(alignment: .leading, spacing: 3) {
                Text(Localized.string("serviceStatus.station.towards", towards))
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 10) {
                    ForEach(trains) { train in
                        HStack(spacing: 3) {
                            Text(train.clock)
                                .strikethrough(train.cancelled)
                                .foregroundStyle(train.cancelled ? Color.cardSecondary : Color.primary)
                            if !train.cancelled, train.delayMinutes > 0 {
                                Text(verbatim: "+\(train.delayMinutes)").foregroundStyle(.orange)
                            }
                        }
                    }
                }
                .font(.footnote.monospacedDigit())
                // Times read left to right in every language
                .environment(\.layoutDirection, .leftToRight)
            }
            Spacer(minLength: 0)
            if let platform = trains.first(where: { !$0.cancelled })?.platform, platform > 0 {
                Text(Localized.string("serviceStatus.station.platform", platform))
                    .font(.caption)
                    .foregroundStyle(Color.cardSecondary)
            }
        }
    }
}

// MARK: - Parts

/// The line's colour, standing in for a number the rider never sees
private struct LineSwatch: View {
    let color: Color

    var body: some View {
        Capsule().fill(color).frame(width: 18, height: 6)
    }
}

extension Color {
    /// The card's quieter text and fills as plain colours: over its material, the hierarchical styles (`.secondary`,
    /// `.quaternary`) come out invisible inside the scroll view
    fileprivate static let cardSecondary = Color(uiColor: .secondaryLabel)
    fileprivate static let cardFill = Color(uiColor: .tertiarySystemFill)
}

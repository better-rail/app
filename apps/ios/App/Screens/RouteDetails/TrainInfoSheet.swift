import BetterRailKit
import BetterRailUI
import SwiftUI

/// `train-info.tsx` (`route-details-train-info.tsx`): the train's cars, front to back with the south end on the left,
/// marking the accessible and bicycle cars, and its car and seat counts. A segmented picker switches between a route's
/// trains. Reads the trains from `NavigationParams`.
struct TrainInfoScreen: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let params = environment.navigationParams
        TrainInfoView(trains: params.trains, initialIndex: params.initialTrainIndex)
    }
}

struct TrainInfoView: View {
    let trains: [Train]
    @State private var selectedIndex: Int

    @Environment(\.appTheme) private var theme

    init(trains: [Train], initialIndex: Int) {
        self.trains = trains
        _selectedIndex = State(initialValue: trains.indices.contains(initialIndex) ? initialIndex : 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            if trains.count > 1 {
                Picker(selection: $selectedIndex) {
                    ForEach(trains.indices, id: \.self) { index in
                        Text(verbatim: String(trains[index].trainNumber)).tag(index)
                    }
                } label: {
                    EmptyView()
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Spacing[5])
                .padding(.top, Spacing[5])
                .haptic(.impactLight, trigger: selectedIndex)
                .accessibilityIdentifier("train-info-train-picker")
            }
            if trains.indices.contains(selectedIndex) {
                // Keyed by train, so the cars' scroll position resets when switching trains
                TrainWagons(train: trains[selectedIndex]).id(trains[selectedIndex].trainNumber)
            }
        }
    }
}

private struct TrainWagons: View {
    let train: Train

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @State private var scrollTarget: Int?
    @State private var taps = 0
    @State private var viewportWidth: CGFloat = 0

    private var wagons: [Wagon] {
        (train.visaWagonData?.wagons ?? []).sorted { $0.position < $1.position }
    }

    /// Car #1 is the front. The south end is always drawn on the left, so riders can tell which platform end the
    /// accessible car (usually in the southern half) stops at.
    private var frontOnRight: Bool {
        Stations.app.heading(ofRun: train.routeStations.map(\.stationId)) != .south
    }

    private var displayWagons: [Wagon] { frontOnRight ? wagons.reversed() : wagons }

    var body: some View {
        let display = displayWagons
        let accessibleIndex = display.firstIndex { $0.handicapped }
        let bicycleIndex = display.firstIndex { $0.bicycle }

        VStack(spacing: 0) {
            Text(
                verbatim:
                    "\(train.trainNumber) \(Localized.string("common.toStationName", Stations.app.name(train.lastStopStationId, language)))"
            )
            .font(theme.stopNameFont(size: theme.hasFont(.stopName) ? 19 : 14, weight: .semibold))
            .foregroundStyle(theme.colors.text)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Spacing[4])
            .padding(.leading, Spacing[5])
            .padding(.bottom, Spacing[4])

            if display.isEmpty {
                Text(Localized.string("routeDetails.noWagonInformationAvailable"))
                    .font(theme.labelFont(size: 15))
                    .foregroundStyle(theme.colors.label)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .padding(.horizontal, Spacing[5])
                    .padding(.vertical, Spacing[6])
            } else {
                cars(display)
                divider
                if accessibleIndex != nil || bicycleIndex != nil {
                    HStack(spacing: Spacing[4]) {
                        if let accessibleIndex {
                            legend("♿", "routeDetails.wheelchairAccessible") { scroll(to: accessibleIndex) }
                        }
                        if let bicycleIndex {
                            legend("🚲", "routeDetails.bicyclesAllowed") { scroll(to: bicycleIndex) }
                        }
                    }
                }
                divider
                let cars = train.visaWagonData?.totalCars
                let seats = train.visaWagonData?.seats
                if cars != nil || seats != nil {
                    HStack(spacing: Spacing[4]) {
                        if let cars { Text(Localized.string("routeDetails.carsCount", cars)) }
                        if let seats { Text(Localized.string("routeDetails.seatsCount", seats)) }
                    }
                    .font(theme.labelFont(size: 14))
                    .foregroundStyle(theme.colors.text)
                    .padding(.top, Spacing[1])
                }
            }
        }
        .haptic(.impactLight, trigger: taps)
    }

    private func cars(_ display: [Wagon]) -> some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 0) {
                if !frontOnRight { directionArrow("←").padding(.trailing, Spacing[2]) }
                ForEach(Array(display.enumerated()), id: \.element.id) { index, wagon in
                    WagonItem(
                        wagon: wagon, isFirst: index == 0, isLast: index == display.count - 1
                    )
                    .padding(.trailing, index == display.count - 1 ? 0 : Spacing[1])
                    .id(index)
                }
                if frontOnRight { directionArrow("→").padding(.leading, Spacing[2]) }
            }
            .padding(.horizontal, Spacing[4])
            .scrollTargetLayout()
            // Centered while the cars fit
            .frame(minWidth: viewportWidth)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewportWidth = $0 }
        .scrollIndicators(.hidden)
        .scrollPosition(id: $scrollTarget, anchor: .leading)
        // Car #1 sits at whichever physical edge holds the front
        .defaultScrollAnchor(frontOnRight ? .trailing : .leading)
        .environment(\.layoutDirection, .leftToRight)
    }

    private func scroll(to index: Int) {
        taps += 1
        withAnimation { scrollTarget = index }
    }

    private func directionArrow(_ arrow: String) -> some View {
        VStack(spacing: Spacing[1]) {
            Text(verbatim: " ").font(theme.labelFont(size: 12, weight: .semibold))
            Text(verbatim: arrow)
                .font(.system(size: 20))
                .foregroundStyle(theme.colors.accentText)
                .frame(height: 50)
        }
        .accessibilityHidden(true)
    }

    private func legend(_ emoji: String, _ key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: Spacing[1]) {
                Text(verbatim: emoji).font(.system(size: 16))
                Text(Localized.string(key))
                    .font(theme.labelFont(size: 13))
                    .foregroundStyle(theme.colors.label)
            }
        }
        .buttonStyle(.plain)
    }

    private var divider: some View {
        Rectangle()
            .fill(theme.colors.separator)
            .frame(height: 1)
            .padding(.vertical, Spacing[4])
    }
}

private struct WagonItem: View {
    let wagon: Wagon
    let isFirst: Bool
    let isLast: Bool

    @Environment(\.appTheme) private var theme

    var body: some View {
        let hasFeatures = wagon.handicapped || wagon.bicycle
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: isFirst ? 12 : 0, bottomLeadingRadius: isFirst ? 12 : 0,
            bottomTrailingRadius: isLast ? 12 : 0, topTrailingRadius: isLast ? 12 : 0)
        VStack(spacing: Spacing[1]) {
            Text(verbatim: String(wagon.position))
                .font(theme.labelFont(size: 12, weight: .semibold))
                .foregroundStyle(theme.colors.accentText)
                .frame(width: 50)
            HStack(spacing: Spacing[1]) {
                if wagon.handicapped { badge("♿") }
                if wagon.bicycle { badge("🚲") }
            }
            .frame(width: 50, height: 50)
            .background(hasFeatures ? theme.colors.primary : theme.colors.secondaryBackground, in: shape)
            .overlay { shape.strokeBorder(theme.colors.primary, lineWidth: hasFeatures || isFirst || isLast ? 1.5 : 1) }
        }
        .accessibilityElement(children: .combine)
    }

    private func badge(_ emoji: String) -> some View {
        Text(verbatim: emoji)
            .font(.system(size: 14))
            .padding(.horizontal, 2)
            .padding(.vertical, 1)
            .background(.white, in: .rect(cornerRadius: 4))
    }
}

#if DEBUG
#Preview("Train info") {
    let wagons = (1...6).map { Wagon(id: $0, position: $0, handicapped: $0 == 4, bicycle: $0 == 2) }
    var train = RouteFixtures.route(8, 5).trains[0]
    train.visaWagonData = VisaWagonData(totalCars: 6, seats: 520, wagons: wagons)
    train.lastStopStationId = 680
    return TrainInfoView(trains: [train, RouteFixtures.route(9, 5).trains[0]], initialIndex: 0)
        .appLanguage(.hebrew)
}
#endif

import BetterRailKit
import BetterRailUI
import SwiftUI

// The card that holds a run of another station's night trains (Android `RouteListScreen.kt`'s `AlternativeRunHeader`
// and `alternativeFrame`, the web's `AlternativeGroup`): a solid banner naming the open station, then the run's trains
// on a light tint, all framed in the accent color. The header and each train are their own rows of the list, so the
// closest-train scrolling and the hour index can land on them; each row draws its slice of the one frame.

/// Which slice of a run's frame a row draws
enum AlternativeFrameSlice {
    case top, middle, bottom
}

enum AlternativeRunStyle {
    static let cornerRadius: CGFloat = 16
    static let border: CGFloat = 2
    /// From the frame's outer edge to a train's card, border included: the times stay close to the regular cards'
    static let cardInset: CGFloat = 6
    /// Between the banner and the first card, and between cards
    static let cardSpacing: CGFloat = Spacing[2]
    /// The banner's text starts where the cards' does: their inset plus their own padding
    static let bannerInset: CGFloat = cardInset + Spacing[4]
}

/// The tinted, accent-bordered container behind one row. It draws the whole rounded frame stretched past the edges
/// other rows own and clips it to this row, so the rows join into one card.
private struct AlternativeFrame: ViewModifier {
    let slice: AlternativeFrameSlice

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.background {
            let shape = RoundedRectangle(cornerRadius: AlternativeRunStyle.cornerRadius, style: .continuous)
            let overflow = AlternativeRunStyle.cornerRadius + AlternativeRunStyle.border
            ZStack {
                // Opaque, so the theme's background art doesn't show through the tint
                shape.fill(theme.colors.background)
                shape.fill(theme.colors.primary.color.opacity(colorScheme == .dark ? 0.22 : 0.12))
                shape.strokeBorder(theme.colors.primary, lineWidth: AlternativeRunStyle.border)
            }
            .padding(.top, slice == .top ? 0 : -overflow)
            .padding(.bottom, slice == .bottom ? 0 : -overflow)
            .clipped()
        }
    }
}

extension View {
    /// Draws this row's slice of its run's frame (see `AlternativeFrame`)
    func alternativeFrame(_ slice: AlternativeFrameSlice) -> some View {
        modifier(AlternativeFrame(slice: slice))
    }

    /// A train's place in its run: inset from the frame, the frame's slice behind it, and the list's usual 12pt
    /// below the run's last train
    func alternativeRunTrain(isLast: Bool) -> some View {
        padding(.horizontal, AlternativeRunStyle.cardInset)
            .padding(.bottom, AlternativeRunStyle.cardSpacing)
            .alternativeFrame(isLast ? .bottom : .middle)
            .padding(.bottom, isLast ? Spacing[3] : 0)
    }
}

/// The banner's title and subtitle, naming the open stations and the picked ones they stand in for
struct AlternativeRunTexts {
    var title: String
    var subtitle: String

    init(
        _ alternative: AlternativeStations, originId: String, destinationId: String, stations: Stations,
        language: AppLanguage
    ) {
        func name(_ id: String) -> String {
            stations[id]?.name(in: language) ?? Localized.string("routeDetails.unknown")
        }
        switch alternative.replaced(originId: originId, destinationId: destinationId) {
        case .origin:
            title = Localized.string("routes.alternativeFromTitle", name(alternative.originId))
            subtitle = Localized.string("routes.alternativeNoTrainsFrom", name(originId))
        case .destination:
            title = Localized.string("routes.alternativeToTitle", name(alternative.destinationId))
            subtitle = Localized.string("routes.alternativeNoTrainsTo", name(destinationId))
        case .both:
            title = Localized.string(
                "routes.alternativeBetweenTitle", name(alternative.originId), name(alternative.destinationId))
            subtitle = Localized.string("routes.alternativeNoTrainsBetween")
        }
    }
}

/// The run's top row: a solid accent banner with white text, as on primary buttons, so riders never take these trains
/// for trains from the station they picked. A large crescent moon peeks in from the end corner.
struct AlternativeRunHeader: View {
    let texts: AlternativeRunTexts

    @Environment(\.appTheme) private var theme

    var body: some View {
        let corners = AlternativeRunStyle.cornerRadius
        VStack(alignment: .leading, spacing: 0) {
            Text(texts.title)
                .font(theme.labelFont(size: 18, weight: .bold))
                .foregroundStyle(theme.colors.whiteText)
            Text(texts.subtitle)
                .font(theme.labelFont(size: 14))
                .foregroundStyle(theme.colors.whiteText.color.opacity(0.95))
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Spacing[3])
        .padding(.horizontal, AlternativeRunStyle.bannerInset)
        // Drawn behind the text, so a long title still reads over it
        .background(alignment: .topTrailing) { CornerMoon() }
        .background(theme.colors.primary)
        .clipShape(
            UnevenRoundedRectangle(topLeadingRadius: corners, topTrailingRadius: corners, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .padding(.bottom, AlternativeRunStyle.cardSpacing)
        .alternativeFrame(.top)
    }
}

/// A 104pt crescent, white at 20%, mostly past the banner's end-side top corner so only about 45×55 of it shows,
/// opening toward the text: `moon.fill`'s bite is at its top right, turned to face the start side.
private struct CornerMoon: View {
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        Image(systemName: "moon.fill")
            .resizable()
            .scaledToFit()
            .frame(width: 104, height: 104)
            // The bite faces right; mirrored in left-to-right, where the text is on the left
            .rotationEffect(.degrees(45))
            .scaleEffect(x: layoutDirection == .rightToLeft ? 1 : -1)
            .foregroundStyle(.white.opacity(0.2))
            // Leading/trailing padding follows the layout direction, so the moon sits at the end corner in both
            .padding(.trailing, -42)
            .padding(.top, -52)
            .accessibilityHidden(true)
    }
}

#if DEBUG
/// HaShalom (4600) → Navon, at night: the trains leave from Savidor (3700) instead
#Preview("Night trains") {
    let stations = (try? Stations.bundled.get()) ?? Stations([])
    let alternative = AlternativeStations(originId: "3700", destinationId: RouteFixtures.destinationId)
    let routes = [RouteFixtures.route(1, 1), RouteFixtures.route(2, 1, minutes: 52, legs: 2)].map { route -> RouteItem in
        var night = route
        night.alternative = alternative
        return night
    }
    ScrollView {
        VStack(spacing: 0) {
            RouteCard(route: RouteFixtures.route(0, 5)).padding(.bottom, Spacing[3])
            AlternativeRunHeader(
                texts: AlternativeRunTexts(
                    alternative, originId: "4600", destinationId: RouteFixtures.destinationId, stations: stations,
                    language: .hebrew))
            ForEach(Array(routes.enumerated()), id: \.element.id) { index, route in
                RouteCard(
                    route: route,
                    stationLabels: AlternativeStationLabels(
                        route, originId: "4600", destinationId: RouteFixtures.destinationId, stations: stations,
                        language: .hebrew)
                )
                .alternativeRunTrain(isLast: index == routes.count - 1)
            }
        }
        .padding(Spacing[3])
    }
    .background(AppTheme.default.colors.background)
    .appLanguage(.hebrew)
}
#endif

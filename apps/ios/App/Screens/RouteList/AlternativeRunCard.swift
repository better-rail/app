import BetterRailKit
import BetterRailUI
import SwiftUI

// The card that holds a run of another station's night trains (Android `RouteListScreen.kt`'s `AlternativeRunHeader`
// and `alternativeSegment`, the web's `AlternativeGroup`): a solid warning-orange banner naming the open station over
// one unified card of trains separated by thin inset dividers, all framed in the app's warning orange. The header and
// each train stay separate rows of the list so closest-train scrolling and the hour index can land on them; each row
// draws its slice of the one frame.

/// Which slice of a run's frame a row draws
enum AlternativeFrameSlice {
    case top, middle, bottom
}

enum AlternativeRunStyle {
    static let cornerRadius: CGFloat = 16
    static let border: CGFloat = 2
    /// Banner and grouped-row horizontal inset: regular card padding plus the 2pt border so text aligns
    static let rowInset: CGFloat = Spacing[4] + border
    static let shadowRadius: CGFloat = 3

    /// The trains' surface: the theme's card color warmed by the frame's orange, lighter than a voucher's gold.
    /// Default theme: #FFF8EE light, #3B352D dark.
    static func rowBackground(_ colors: SemanticColors) -> DynamicColor {
        colors.inputBackground.mixed(with: colors.voucherBorder, light: 0.08, dark: 0.16)
    }

    /// The hairline between trains, a deeper mix so it still reads on the warm surface. Default: #FDD089 / #604B2A.
    static func divider(_ colors: SemanticColors) -> DynamicColor {
        colors.inputBackground.mixed(with: colors.voucherBorder, light: 0.55, dark: 0.55)
    }
}

extension DynamicColor {
    /// Moves each appearance's color `light` / `dark` of the way toward `other`'s; system colors stay as they are
    fileprivate func mixed(with other: DynamicColor, light lightAmount: Double, dark darkAmount: Double) -> DynamicColor {
        func mix(_ base: ColorToken, _ tint: ColorToken, _ amount: Double) -> ColorToken {
            guard case .argb(let a) = base, case .argb(let b) = tint else { return base }
            func channel(_ shift: UInt32) -> UInt32 {
                let from = Double((a >> shift) & 0xFF), to = Double((b >> shift) & 0xFF)
                return UInt32((from + (to - from) * amount).rounded()) << shift
            }
            return .argb(0xFF00_0000 | channel(16) | channel(8) | channel(0))
        }
        return DynamicColor(light: mix(light, other.light, lightAmount), dark: mix(dark, other.dark, darkAmount))
    }
}

/// The orange-bordered container for one row in an alternative run. Draws the opaque card surface behind the row and
/// strokes the outer rounded frame on top, stretched past the edges other rows own and clipped to this row, so the
/// banner and rows join seamlessly into one card.
private struct AlternativeFrame: ViewModifier {
    let slice: AlternativeFrameSlice

    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        let corners = AlternativeRunStyle.cornerRadius
        let shape = RoundedRectangle(cornerRadius: corners, style: .continuous)
        let overflow = corners + AlternativeRunStyle.border
        content
            .background {
                // Opaque, so the theme's background art doesn't show through
                shape.fill(AlternativeRunStyle.rowBackground(theme.colors))
                    .padding(.top, slice == .top ? 0 : -overflow)
                    .padding(.bottom, slice == .bottom ? 0 : -overflow)
                    .clipped()
            }
            .clipShape(sliceClipShape(corners: corners))
            .background {
                // The whole card's faint shadow (as a regular card's), masked to this row's band widened outward only
                // on the card's outer edges, so the rows' shadows meet without seams
                let reach = AlternativeRunStyle.shadowRadius * 3
                shape.fill(AlternativeRunStyle.rowBackground(theme.colors))
                    .padding(.top, slice == .top ? 0 : -overflow)
                    .padding(.bottom, slice == .bottom ? 0 : -overflow)
                    .shadow(color: Palette.black.color.opacity(0.05), radius: AlternativeRunStyle.shadowRadius)
                    .mask {
                        Rectangle()
                            .padding(.horizontal, -reach)
                            .padding(.top, slice == .top ? -reach : 0)
                            .padding(.bottom, slice == .bottom ? -reach : 0)
                    }
                    .allowsHitTesting(false)
            }
            .overlay {
                shape.strokeBorder(theme.colors.voucherBorder, lineWidth: AlternativeRunStyle.border)
                    .padding(.top, slice == .top ? 0 : -overflow)
                    .padding(.bottom, slice == .bottom ? 0 : -overflow)
                    .clipped()
                    .allowsHitTesting(false)
            }
    }

    private func sliceClipShape(corners: CGFloat) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: slice == .top ? corners : 0,
            bottomLeadingRadius: slice == .bottom ? corners : 0,
            bottomTrailingRadius: slice == .bottom ? corners : 0,
            topTrailingRadius: slice == .top ? corners : 0,
            style: .continuous)
    }
}

private struct AlternativeRunTrainModifier: ViewModifier {
    let isFirst: Bool
    let isLast: Bool

    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if !isFirst {
                    Rectangle()
                        .fill(AlternativeRunStyle.divider(theme.colors))
                        .frame(height: 0.5)
                        .padding(.horizontal, AlternativeRunStyle.rowInset)
                        .allowsHitTesting(false)
                }
            }
            .alternativeFrame(isLast ? .bottom : .middle)
            .padding(.bottom, isLast ? Spacing[3] : 0)
    }
}

extension View {
    /// Draws this row's slice of its run's frame (see `AlternativeFrame`)
    func alternativeFrame(_ slice: AlternativeFrameSlice) -> some View {
        modifier(AlternativeFrame(slice: slice))
    }

    /// A train's place in its unified run card: a thin inset divider above every row after the first, the frame's
    /// slice around it, and the list's usual 12pt below the run's last train
    func alternativeRunTrain(isFirst: Bool, isLast: Bool) -> some View {
        modifier(AlternativeRunTrainModifier(isFirst: isFirst, isLast: isLast))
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

/// The orange banner naming the open stations and the picked ones they stand in for, so riders never take these
/// trains for trains from the station they picked. Dark brown on the light theme's bright orange and white on the dark
/// theme's deep one both pass AA.
private struct AlternativeBanner: View {
    let texts: AlternativeRunTexts
    /// A warning sign before the texts, where the banner stands alone as a warning (route details). Drawn in the text's
    /// color: the ⚠️ emoji's yellow barely shows on the orange
    var showsWarningSign = false

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var onBanner: Color {
        colorScheme == .dark ? .white : Color(red: 0x4D / 255, green: 0x34 / 255, blue: 0)
    }

    var body: some View {
        HStack(spacing: Spacing[3]) {
            // At accessibility text sizes the texts need the room more
            if showsWarningSign, !dynamicTypeSize.isAccessibilitySize {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(onBanner)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(texts.title)
                    .font(theme.labelFont(size: 18, weight: .bold))
                    .foregroundStyle(onBanner)
                Text(texts.subtitle)
                    .font(theme.labelFont(size: 14))
                    .foregroundStyle(onBanner)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Spacing[3])
        .padding(.horizontal, AlternativeRunStyle.rowInset)
        .background(theme.colors.voucherBorder)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
    }
}

/// The run's top row in the list: the banner, the top of the run's frame
struct AlternativeRunHeader: View {
    let texts: AlternativeRunTexts

    var body: some View {
        let corners = AlternativeRunStyle.cornerRadius
        AlternativeBanner(texts: texts)
            .clipShape(
                UnevenRoundedRectangle(topLeadingRadius: corners, topTrailingRadius: corners, style: .continuous))
            .alternativeFrame(.top)
    }
}

/// Route details' warning for another station's train: the list's banner atop the timeline, edge to edge as the
/// screen's other warnings (inset and rounded in the split layout's column)
struct AlternativeRouteWarning: View {
    let texts: AlternativeRunTexts

    @Environment(\.isSplitDetail) private var isSplitDetail

    var body: some View {
        AlternativeBanner(texts: texts, showsWarningSign: true)
            .clipShape(.rect(cornerRadius: isSplitDetail ? 16 : 0, style: .continuous))
            .padding(.horizontal, isSplitDetail ? Spacing[4] : 0)
            .padding(.bottom, Spacing[4])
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
                RouteCard(route: route, isGrouped: true)
                    .alternativeRunTrain(isFirst: index == 0, isLast: index == routes.count - 1)
            }
        }
        .padding(Spacing[3])
    }
    .background(AppTheme.default.colors.background)
    .appLanguage(.hebrew)
}
#endif

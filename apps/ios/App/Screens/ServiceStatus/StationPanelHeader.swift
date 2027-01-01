import BetterRailKit
import BetterRailUI
import SwiftUI

/// `components/station-header.tsx`: the top of a station's card, like a place card in Apple Maps: the station's photo
/// across the sheet, its name over it, and two pills saying how it is doing and whether it is open. The bell and the
/// close button are the sheet's toolbar items (`StationScreen`). A station without a photo gets the same layout on the
/// sheet's own colour.
struct StationPanelHeader: View {
    let stationId: String
    let name: String
    let card: StationCardStatus
    let text: ServiceStatusText
    var onShowStatus: () -> Void = {}
    var onShowOpen: () -> Void = {}

    @Environment(\.appTheme) private var theme
    @Environment(\.stationSheet) private var sheet
    @Environment(\.stationSheetFoot) private var foot
    @State private var width: CGFloat = 0

    /// The header's height without a photo, and the least and most it may be with one
    private static let plainHeight: CGFloat = 200
    private static let photoHeights: ClosedRange<CGFloat> = 180...300

    var body: some View {
        let photo = StationPhotos.uiImage(for: stationId)
        let overPhoto = photo != nil
        let whole = height(for: photo)
        // On a sheet drawn down to a strip it is all there is, and its foot the screen's
        let covered = sheet.flatMap { $0.isUp ? $0.covered : nil } ?? .infinity
        let cut = min(max(0, whole - covered), whole / 2)
        // What floats there is over the photo then, and the name and the pills over that
        let folded = min(max(0, whole + foot - covered), foot)
        let shown = whole - cut + (folded > 0 ? max(0, covered - whole) * min(1, folded / 50) : 0)
        let under = foot > 0 ? min(max(0, shown + foot - covered), foot) : min(cut, 20)
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: Spacing[3])
            Text(name)
                .font(.heebo(24, weight: .bold))
                .foregroundStyle(overPhoto ? Color.white : theme.colors.text.color)
                .shadow(color: .black.opacity(overPhoto ? 0.5 : 0), radius: 4, y: 1)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, Spacing[2])
            GlassEffectContainer {
                WrappingRow(spacing: Spacing[2]) {
                    Button(action: onShowStatus) {
                        StationStatusPill(card: card, text: text, style: .glass(overPhoto: overPhoto))
                    }
                    .buttonStyle(.plain)
                    Button(action: onShowOpen) {
                        StationOpenPill(card: card, text: text, style: .glass(overPhoto: overPhoto))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        // Room for the sheet's grabber and toolbar above the name
        .padding(.top, Spacing[5])
        .padding(.bottom, Spacing[3] + under)
        .padding(.horizontal, Spacing[4])
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: shown)
        .background {
            if let photo {
                // The whole photo across the sheet, under the planner's wash
                Color.clear
                    .overlay { Image(uiImage: photo).resizable().scaledToFill() }
                    .overlay {
                        LinearGradient(
                            colors: [.black.opacity(0.05), .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                    }
                    .clipped()
                    // Pulled past the top, the photo grows up into the gap rather than leaving it blank
                    .visualEffect { content, proxy in
                        let pull = max(0, proxy.frame(in: .scrollView(axis: .vertical)).minY)
                        return content.scaleEffect(1 + pull / max(proxy.size.height, 1), anchor: .bottom)
                    }
                    .accessibilityHidden(true)
            } else {
                theme.colors.background.color
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("station-header")
    }

    /// A photo sets the height from its own proportions, within reason, so the whole of it shows across the sheet
    private func height(for photo: UIImage?) -> CGFloat {
        guard let photo, photo.size.width > 0, width > 0 else { return Self.plainHeight }
        let natural = (width * photo.size.height / photo.size.width).rounded()
        return min(max(natural, Self.photoHeights.lowerBound), Self.photoHeights.upperBound)
    }
}

extension EnvironmentValues {
    /// The sheet over the status map that a station's card is on
    @Entry var stationSheet: SheetTracker?
    /// How far up from that sheet's foot something floats over the card
    @Entry var stationSheetFoot: CGFloat = 0
}

/// How a pill of the station's header is drawn
enum StationPillStyle {
    /// On glass, over the photo (dark) or the sheet's own colour
    case glass(overPhoto: Bool)
    /// A tinted capsule in explicit colours, for the compact card over the map
    case plain(StatusPalette)
}

/// How the station is doing: "Good service", "Delays · Minor delays", "Cancellations", "Closed"
struct StationStatusPill: View {
    let card: StationCardStatus
    let text: ServiceStatusText
    let style: StationPillStyle

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let kind = card.kind
        // On the darkened photo the brighter (dark-mode) colour reads best
        let dot: Color =
            if let kind {
                if case .glass(overPhoto: true) = style { kind.fill.color(for: .dark) } else { kind.fill.color(for: colorScheme) }
            } else {
                StationPill.grey
            }
        let label = kind.map(text.kindLabel) ?? "…"
        let detail: String? =
            // A lone cancellation is filed under severe delays, which its pill shouldn't say
            if let kind, let level = card.status.level,
                kind == .delays || (kind == .cancellations && level != .severeDelays)
            {
                text.levelLabel(level)
            } else {
                nil
            }
        StationPill(
            heading: Localized.string("serviceStatus.station.status"), dot: dot,
            text: detail.map { "\(label) · \($0)" } ?? label, style: style
        )
        .accessibilityIdentifier(kind.map { "station-kind-\($0.rawValue)" } ?? "station-kind-loading")
    }
}

/// Open or closed, and until or from when
struct StationOpenPill: View {
    let card: StationCardStatus
    let text: ServiceStatusText
    let style: StationPillStyle

    var body: some View {
        let heading = Localized.string("serviceStatus.station.openNow")
        switch card.openState {
        case nil:
            StationPill(heading: heading, dot: StationPill.grey, text: "…", style: style)
        case .unknown:
            StationPill(heading: heading, dot: StationPill.grey, text: "–", style: style)
        case .some(let state):
            let isOpen = if case .open = state { true } else { false }
            let word = Localized.string(isOpen ? "serviceStatus.station.open" : "serviceStatus.station.closedNow")
            let detail = text.openStateDetail(state, today: card.clock.day)
            StationPill(
                heading: heading, dot: isOpen ? StationPill.green : StationPill.grey,
                text: detail.map { "\(word) · \($0)" } ?? word, style: style
            )
            .accessibilityIdentifier("station-open-\(isOpen ? "open" : "closed")")
        }
    }
}

/// A dot in a colour and a few words, on a pill
private struct StationPill: View {
    static let green = Color(red: 0x4C / 255, green: 0xD9 / 255, blue: 0x64 / 255)
    static let grey = Color(red: 0xAE / 255, green: 0xAE / 255, blue: 0xB2 / 255)

    /// What the pill is about, read out before its value and not drawn: the value speaks for itself
    let heading: String
    let dot: Color
    let text: String
    let style: StationPillStyle

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let content = HStack(spacing: Spacing[2]) {
            Circle().fill(dot).frame(width: 9, height: 9)
            Text(text)
                .font(.heebo(14, weight: .semibold))
                .lineLimit(1)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        Group {
            switch style {
            case .glass(let overPhoto):
                content
                    .foregroundStyle(overPhoto ? Color.white : theme.colors.text.color)
                    .padding(.horizontal, Spacing[3])
                    .padding(.vertical, Spacing[2])
                    // Untinted glass turns pale over a bright photo and washes out the white text
                    .glassEffect(.regular.tint(overPhoto ? .black.opacity(0.5) : nil).interactive(), in: .capsule)
                    .environment(\.colorScheme, overPhoto ? .dark : colorScheme)
                    .contentShape(.capsule)
            case .plain(let palette):
                content
                    .foregroundStyle(palette.text)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(palette.chip, in: .capsule)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(heading): \(text)")
    }
}

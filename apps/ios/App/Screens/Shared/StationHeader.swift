import BetterRailKit
import BetterRailUI
import SwiftUI

/// `route-details-header.tsx` (Liquid Glass branch): the origin's photo under a dark gradient, and the two station
/// pills with the swap button overlapping its bottom edge. Shared by the route list, route details and the active ride.
///
/// Put it at the top of a screen that uses `.transparentOverPhotoBar()`, so the photo runs under the status bar and
/// the transparent navigation bar; content below it starts 2pt under the pills, as in RN. The bar's buttons (favorite,
/// menu) belong to each screen's `.toolbar`.
struct StationHeader: View {
    let originId: String
    let destinationId: String
    /// 200, or 155 on the active ride
    var photoHeight: CGFloat = 200
    /// Only the route list lets the rider change the stations; elsewhere the pills and the swap button are inert
    var isEditable = false
    var onSelectOrigin: () -> Void = {}
    var onSelectDestination: () -> Void = {}
    var onSwap: () -> Void = {}
    /// The origin's photo, already decoded, instead of the asset (the pinned copy draws it in its first frame)
    var preparedPhoto: UIImage?
    /// Fills the header's frame with the screen color under the pills, so a copy of the header hides the screen's own
    /// header under it
    var isOpaque = false

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var swaps = 0

    var body: some View {
        VStack(spacing: 0) {
            photo
                .frame(height: photoHeight)
                .overlay {
                    LinearGradient(
                        colors: [.black.opacity(0.75), .black.opacity(0.05)], startPoint: .top, endPoint: .bottom)
                }
            ZStack {
                HStack(spacing: Spacing[5]) {
                    pill(originId, role: "plan.origin", action: onSelectOrigin)
                    pill(destinationId, role: "plan.destination", action: onSelectDestination)
                }
                swapButton
            }
            // RN: `top: -20` moves the row up without moving what follows; its -30 bottom margin and the screens'
            // 12pt margin set where content starts
            .offset(y: -20)
            .padding(.bottom, Spacing[3] - 30)
        }
        .background { if isOpaque { theme.colors.background.color } }
        .haptic(.impactMedium, trigger: swaps)
    }

    @ViewBuilder private var photo: some View {
        if let preparedPhoto {
            // StationPhoto's layout
            Color.clear
                .overlay { Image(uiImage: preparedPhoto).resizable().scaledToFill() }
                .clipped()
                .accessibilityHidden(true)
        } else {
            StationPhoto(stationId: originId, showsPlaceholder: false)
        }
    }

    private func pill(_ stationId: String, role: String, action: @escaping () -> Void) -> some View {
        let station = (try? Stations.bundled.get())?[stationId]
        let name = station?.name(in: language) ?? ""
        let label = "\(Localized.string(role)): \(name)"
        return Button(action: action) {
            StationName(name: name, shortName: station?.shortName(in: language))
                .padding(Spacing[2])
                // RN: half the screen less 16, so the pills reach 4pt from the edges
                .containerRelativeFrame(.horizontal) { width, _ in width / 2 - 16 }
        }
        .buttonStyle(.tintedGlass(theme.colors.secondaryLighter.color, in: .roundedRectangle(25)))
        .inert(!isEditable, accessibilityLabel: label, action: action)
        .accessibilityHint(Localized.string("plan.selectStation"))
    }

    private var swapButton: some View {
        let swap = {
            swaps += 1
            onSwap()
        }
        return Button(action: swap) {
            Image(systemName: "arrow.left")
                .resizable()
                .scaledToFit()
                .fontWeight(.semibold)
                .frame(width: 15, height: 15)
                .foregroundStyle(theme.colors.whiteText)
                // The symbol points left: toward the destination in RTL, flipped in LTR
                .rotationEffect(layoutDirection == .leftToRight ? .degrees(180) : .zero)
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.tintedGlass(theme.colors.secondary.color, in: .circle))
        // 8pt past the circle still swaps
        .contentShape(.interaction, .rect.inset(by: -Spacing[2]))
        .inert(!isEditable, accessibilityLabel: Localized.string("plan.switchStations"), action: swap)
        .accessibilityHint(Localized.string("plan.switchStationsHint"))
    }
}

extension View {
    /// Off the route list the pills and the swap button take no touches but keep the editable look (a disabled
    /// system glass button turns gray, and the pinned header copy must match); VoiceOver reads them as dimmed
    fileprivate func inert(_ isInert: Bool, accessibilityLabel: String, action: @escaping () -> Void)
        -> some View
    {
        allowsHitTesting(!isInert)
            .accessibilityRepresentation {
                Button(accessibilityLabel, action: action).disabled(isInert)
            }
    }
}

/// The full name on one line, or the short name when the full one would wrap (`route-station-name-button.tsx`).
private struct StationName: View {
    let name: String
    let shortName: String?

    @Environment(\.appTheme) private var theme

    var body: some View {
        Group {
            if let shortName, shortName != name {
                ViewThatFits(in: .horizontal) {
                    label(name).lineLimit(1)
                    label(shortName)
                }
            } else {
                label(name)
            }
        }
        // RN's maxFontSizeMultiplier 1.1: no step above the default size fits under it
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(theme.subheadingFont(size: 14, weight: .semibold))
            .foregroundStyle(theme.colors.text)
            .opacity(0.8)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}

#if DEBUG
#Preview("Station header") {
    NavigationStack {
        VStack(spacing: 0) {
            StationHeader(originId: RouteFixtures.originId, destinationId: RouteFixtures.destinationId, isEditable: true)
            ScrollView {
                VStack(spacing: Spacing[3]) {
                    ForEach(RouteFixtures.cards.prefix(4)) { $0.view }
                }
                .padding(.horizontal, Spacing[3])
            }
        }
        .background(AppTheme.default.colors.background)
        .transparentOverPhotoBar()
    }
    .appLanguage(.hebrew)
}
#endif

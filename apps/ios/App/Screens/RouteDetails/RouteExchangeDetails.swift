import BetterRailKit
import BetterRailUI
import SwiftUI

/// `route-exchange-details.tsx`: the change between two trains: where, which platform, how long the wait is and whether
/// the delays or the live positions put the connection at risk; the button picks another change station.
struct RouteExchangeDetails: View {
    let first: Train
    let second: Train
    let now: Date
    /// Nil when no other station works: the button shows, inert
    let onChangeStation: (() -> Void)?

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let exchange = Exchange(first: first, second: second, now: now)
        let roomy = Typography.fontScale(dynamicTypeSize) > 1
        HStack(spacing: 0) {
            ChangeDirectionButton(action: onChangeStation)
                .padding(.trailing, Spacing[2])
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: Localized.string("routeDetails.changeAt") + Stations.app.name(first.destinationStationId, language))
                    .font(theme.subheadingFont(size: 18))
                    .foregroundStyle(theme.colors.text)
                    .padding(.bottom, Spacing[1])
                info(.glyph(.important), platformText).padding(.bottom, Spacing[1])
                if exchange.isAcrossTheIsland {
                    info(.glyph(.walking), Localized.string("routeDetails.acrossPlatform")).padding(.bottom, Spacing[1])
                }
                if !exchange.isMissed, exchange.live == .unknown {
                    info(.glyph(.clock), Localized.string("routeDetails.waitingTime", waitingText(exchange.wait)))
                        .padding(.bottom, exchange.isSafe ? (roomy ? Spacing[3] : 0) : Spacing[1])
                }
                if exchange.live == .stillAtStation {
                    info(.info(liveColor), Localized.string("routeDetails.connectionStillAtStation"), bold: liveColor)
                        .padding(.bottom, roomy ? Spacing[3] : 0)
                }
                if !exchange.isSafe, exchange.live != .stillAtStation {
                    info(.info(theme.colors.error), warningText(exchange), bold: theme.colors.error)
                        .padding(.bottom, roomy ? Spacing[3] : 0)
                }
            }
            .maxFontScale(1.2)
            .layoutPriority(1)
        }
        .padding(Spacing[4])
        .frame(maxWidth: .infinity)
        .background(theme.colors.secondaryLighter)
    }

    private enum Icon {
        case glyph(Glyph)
        case info(DynamicColor)
    }

    private func info(_ icon: Icon, _ text: String, bold color: DynamicColor? = nil) -> some View {
        HStack(spacing: 5) {
            Group {
                switch icon {
                case .glyph(let glyph): glyph.image.resizable()
                case .info(let tint): Image(systemName: "info.circle.fill").resizable().foregroundStyle(tint)
                }
            }
            .frame(width: 25, height: 25)
            .accessibilityHidden(true)
            Text(text)
                .font(theme.labelFont(size: 16, weight: color == nil ? .regular : .bold))
                .foregroundStyle(color ?? theme.colors.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var platformText: String {
        first.destinationPlatform == second.originPlatform
            ? "\(Localized.string("routeDetails.platformStay")) \(first.destinationPlatform)"
            : "\(Localized.string("routeDetails.platformChange")) \(second.originPlatform)"
    }

    // Amber for "not settled yet": dark enough to read on the light card, bright on the dark one
    private var liveColor: DynamicColor { DynamicColor(light: .argb(0xFF9A_5800), dark: .argb(0xFFFF_D60A)) }

    /// Hebrew attaches כ with a hyphen before digits ("כ-5 דקות") but directly before words ("כשתי דקות")
    private func waitingText(_ wait: TimeInterval) -> String {
        let text = DurationFormat.route(wait, language: language)
        return language == .hebrew && text.first?.isNumber == true ? "-\(text)" : text
    }

    private func warningText(_ exchange: Exchange) -> String {
        Localized.string(
            exchange.live == .left
                ? "routeDetails.connectionLeft" : exchange.isMissed ? "routeDetails.missedChange" : "routeDetails.unsafeChange")
    }

    /// The change's timing with the current delays
    private struct Exchange {
        static let safeMinutes = 3

        let wait: TimeInterval
        let isMissed: Bool
        let isSafe: Bool
        let live: ConnectionStatus
        let isAcrossTheIsland: Bool

        init(first: Train, second: Train, now: Date) {
            let arrival = first.arrivalTime.addingTimeInterval(TimeInterval(first.arrivalDelay) * 60)
            let departure = second.departureTime.addingTimeInterval(TimeInterval(second.departureDelay) * 60)
            // The delays put the connecting train's departure at or before our arrival
            isMissed = arrival >= departure
            wait = isMissed ? 0 : departure.timeIntervalSince(arrival)
            isSafe = Int(wait / 60) >= Self.safeMinutes
            // The live positions replace the delay-based guess when they say more
            live = isSafe ? .unknown : ConnectionStatus(first: first, second: second, now: now)
            // Both platforms share one island, so there's no bridge or underpass to cross
            isAcrossTheIsland = IslandPlatforms.acrossTheIsland(
                stationId: String(first.destinationStationId), first.destinationPlatform, second.originPlatform)
        }
    }
}

/// `change-direction-button.tsx`, turned on its side: a tinted glass circle with the up-down arrows. Without an action
/// it shows but does nothing, and VoiceOver skips it.
struct ChangeDirectionButton: View {
    let action: (() -> Void)?

    @Environment(\.appTheme) private var theme

    var body: some View {
        // RN sizes it by the screen's height
        let screenHeight =
            (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.bounds.height ?? 874
        let (size, iconSize): (CGFloat, CGFloat) = screenHeight > 900 ? (75, 37) : screenHeight > 730 ? (70, 35) : (62.5, 32.5)
        Button {
            action?()
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .resizable()
                .scaledToFit()
                .fontWeight(.semibold)
                .frame(width: iconSize, height: iconSize)
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .glassEffect(.regular.tint(theme.colors.secondary.color).interactive(action != nil), in: .circle)
        }
        .buttonStyle(.unstyled)
        .rotationEffect(.degrees(90))
        .scaleEffect(0.95)
        .disabled(action == nil)
        .accessibilityHidden(action == nil)
        .accessibilityLabel(Localized.string("routeDetails.changeStation"))
        .accessibilityHint(Localized.string("routeDetails.changeStationHint"))
        .accessibilityIdentifier("change-station-button")
    }
}

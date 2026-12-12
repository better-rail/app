import BetterRailKit
import BetterRailUI
import SwiftUI

/// `station-card.tsx` (Liquid Glass branch): a station's photo under a dark gradient with its name, or "Select Station"
/// without one. The change-station picker adds badges, a selection mark and a loading overlay. Shared by the planner
/// and the station picker.
struct StationCard: View {
    struct Badge: Hashable {
        var label: String
        var systemImage: String?
        var highlight = false
    }

    let station: Station?
    var badges: [Badge] = []
    var isSelected = false
    var isLoading = false

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.screenHeight) private var screenHeight

    var body: some View {
        Group {
            if let station {
                photo(station)
            } else {
                empty
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height(screenHeight: screenHeight))
        .background(theme.colors.inputPlaceholderBackground, in: .rect(cornerRadius: 14))
        .clipShape(.rect(cornerRadius: 14))
        .shadow(color: Palette.black.color.opacity(0.2), radius: 3, y: 1)
        .contentShape(.rect(cornerRadius: 14))
        .contentShape(.contextMenuPreview, .rect(cornerRadius: 14))
    }

    private func photo(_ station: Station) -> some View {
        ZStack(alignment: .bottomLeading) {
            if station.image != nil {
                StationPhoto(stationId: station.id)
            } else {
                // A station without a photo gets RN's warm gradient
                LinearGradient(
                    colors: [SemanticColors.base.secondaryLighter.color(for: .light), Color(red: 1, green: 0.851, blue: 0.761)],
                    startPoint: .leading, endPoint: .trailing)
            }
            LinearGradient(
                colors: [.black.opacity(0.05), .black.opacity(colorScheme == .dark ? 0.75 : 0.65)],
                startPoint: .top, endPoint: .bottom)

            Text(station.name(in: language))
                .font(theme.headingFont(size: 22))
                .foregroundStyle(Palette.white.color)
                .shadow(color: Palette.black.color, radius: 3, y: 1)
                .multilineTextAlignment(.leading)
                .dynamicTypeSize(...Typography.maxDynamicTypeSize)
                .padding(.leading, Spacing[3])
                .padding(.bottom, Spacing[2])

            if !badges.isEmpty { badgeColumn }
            if isSelected { selectionMark }
            if isLoading {
                Color.black.opacity(0.45)
                    .overlay { ProgressView().controlSize(.large).tint(.white) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(([station.name(in: language)] + badges.map(\.label)).joined(separator: ", "))
    }

    private var empty: some View {
        VStack(spacing: Spacing[2]) {
            Glyph.railwayStation.image
                .resizable()
                .frame(width: 48, height: 48)
                .foregroundStyle(theme.colors.dim)
                .accessibilityHidden(true)
            Text(Localized.string("plan.selectStation"))
                .font(.heebo(16))
                .foregroundStyle(theme.colors.dim)
                .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var badgeColumn: some View {
        VStack(alignment: .trailing, spacing: Spacing[1]) {
            ForEach(badges, id: \.self) { badge in
                let content = badge.highlight ? Palette.white.color : Palette.black.color
                HStack(spacing: 5) {
                    if let systemImage = badge.systemImage {
                        Image(systemName: systemImage).font(.system(size: 11, weight: .bold)).foregroundStyle(content)
                    }
                    Text(badge.label)
                        .font(.heebo(13, weight: .semibold))
                        .foregroundStyle(content)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                }
                .padding(.horizontal, Spacing[2])
                .padding(.vertical, 3)
                .background(
                    badge.highlight ? AnyShapeStyle(theme.colors.success) : AnyShapeStyle(Color.white.opacity(0.92)),
                    in: .capsule)
                .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(Spacing[2])
    }

    private var selectionMark: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 14).strokeBorder(theme.colors.link, lineWidth: 3)
            Circle()
                .fill(theme.colors.link)
                .overlay { Circle().strokeBorder(.white, lineWidth: 2) }
                .overlay {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
                }
                .frame(width: 26, height: 26)
                .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                .padding(Spacing[2])
        }
        .allowsHitTesting(false)
    }

    /// RN's `getCardHeight`, by the screen's height
    static func height(screenHeight: CGFloat) -> CGFloat {
        switch screenHeight {
        case 900...: 190
        case 780...: 178.5
        case 730...: 157.5
        case 600...: 135
        default: 120
        }
    }
}

/// RN's `TouchableScale` (`activeScale`, `friction`): the view springs smaller while pressed.
struct ScaleButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.95

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

extension EnvironmentValues {
    /// RN's `rt.screen.height`: the window's full height, which sizes the station cards and the swap button
    @Entry var screenHeight: CGFloat = 852
}

extension View {
    /// Measures the window's full height (including the safe areas) into `\.screenHeight` for the views below
    func measuresScreenHeight() -> some View {
        modifier(ScreenHeightReader())
    }
}

private struct ScreenHeightReader: ViewModifier {
    @State private var height: CGFloat?

    func body(content: Content) -> some View {
        content
            .environment(\.screenHeight, height ?? 852)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            } action: { height = $0 }
    }
}

#Preview("Station cards") {
    let stations = try! Stations.bundled.get()
    ScrollView {
        VStack(spacing: Spacing[4]) {
            StationCard(station: stations["3700"])
            StationCard(station: nil)
            StationCard(
                station: stations["4600"],
                badges: [
                    .init(label: "Train starts here", systemImage: "star.fill", highlight: true),
                    .init(label: "Same platform", systemImage: "checkmark"),
                ],
                isSelected: true)
            StationCard(station: stations["680"], isLoading: true)
        }
        .padding()
    }
    .appLanguage(.english)
}

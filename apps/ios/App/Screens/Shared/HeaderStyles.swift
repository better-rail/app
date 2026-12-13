import BetterRailUI
import SwiftUI

// RN's headers per screen (open question 3 in MIGRATION_PLAN.md): the planner draws its own, the route list and route
// details keep a transparent bar over the station photo, stacks on RN's legacy appearance keep an opaque themed bar,
// and form sheets keep RN's sheet background.

extension View {
    /// RN's `headerTintColor` (accentText) for the back button and bar items. Apply it to each `NavigationStack`: the
    /// bar takes the stack's tint. The header modifiers below reset the tint for their screen's content, so controls
    /// keep the system colors as in RN; declare a screen's `.toolbar` after them so its items take the accent.
    func headerTint() -> some View {
        modifier(HeaderTint())
    }

    /// `enableLegacyHeaderAppearance` (settings, voucher and similar stacks): an opaque bar in the navigation theme's
    /// card color, the title in the theme's heading font.
    /// - Parameter titleSize: 19 in settings, 17 in the voucher flow
    func legacyOpaqueNavigationBar(title: String, titleSize: CGFloat = 19) -> some View {
        modifier(LegacyOpaqueNavigationBar(title: title, titleSize: titleSize))
    }

    /// The route list and route details: no title, a transparent bar with dark glass items over the photo (RN's
    /// `headerTransparent` under a dark navigation theme), and a light status bar. The screen runs under the bar, so
    /// put a `StationHeader` at its top.
    /// `overPhoto: false` keeps the bar's items in the label color, for a screen shown without its photo
    func transparentOverPhotoBar(overPhoto: Bool = true) -> some View {
        modifier(TransparentOverPhotoBar(overPhoto: overPhoto))
    }

    /// RN's `formSheetOptions`: sized to its content (`fitToContents`) with a grabber, on the default iOS 26 sheet
    /// material (RN's transparent `contentStyle`). Form sheets have no navigation bar; the title is content.
    func formSheet() -> some View {
        modifier(FitToContentsSheet())
    }

    /// RN's `stationSheetOptions`: a station's card is a long page, so the sheet opens to most of the screen and grows
    /// to all of it, like a place card in Maps, on the screen's background.
    func stationSheet() -> some View {
        modifier(StationSheet())
    }
}

private struct StationSheet: ViewModifier {
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
            .presentationDetents([.fraction(0.7), .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(theme.colors.background.color)
    }
}

private struct HeaderTint: ViewModifier {
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content.tint(theme.colors.accentText)
    }
}

private struct LegacyOpaqueNavigationBar: ViewModifier {
    let title: String
    let titleSize: CGFloat

    @Environment(\.appTheme) private var theme
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        content
            // The system blue RN's controls keep (cursor, menus); nil would take the stack's label-colored bar tint
            .tint(Color.blue)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title)
                        .font(theme.headingFont(size: titleSize, weight: .regular))
                        .foregroundStyle(titleColor.color)
                        .lineLimit(1)
                }
            }
            // A trait-resolved color: the bar doesn't resolve a ShapeStyle in the screen's color scheme
            .toolbarBackground(barColor.color, for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
            // The opaque UIKit bar's hairline shadow, which the SwiftUI bar background drops
            .safeAreaInset(edge: .top, spacing: 0) {
                Rectangle().fill(Color.black.opacity(0.3)).frame(height: 1 / displayScale)
            }
    }

    // React Navigation's theme: a theme with its own surfaces paints the bar in its background; the default theme
    // keeps DefaultTheme / DarkTheme's card
    private var barColor: DynamicColor {
        theme.hasOwnColors ? theme.colors.background : DynamicColor(light: .argb(0xFFFFFFFF), dark: .argb(0xFF121212))
    }

    /// native-stack colors the title with `headerTintColor` (accentText)
    private var titleColor: DynamicColor { theme.colors.accentText }
}

private struct TransparentOverPhotoBar: ViewModifier {
    let overPhoto: Bool
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
            .tint(nil as Color?)
            .ignoresSafeArea(.container, edges: .top)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            // Also turns the status bar light while the bar shows
            .toolbarColorScheme(overPhoto ? .dark : nil, for: .navigationBar)
    }
}

private struct FitToContentsSheet: ViewModifier {
    @State private var height: CGFloat = 200

    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .presentationDetents([.height(height)])
            .presentationDragIndicator(.visible)
    }
}

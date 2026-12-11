import BetterRailKit
import SwiftUI

/// RN's `Button` (`components/button/button.tsx`) on Liquid Glass: a tinted, interactive glass slab at least 55pt
/// tall (up to 66pt with Dynamic Type) with the theme's button font.
///
/// Holds glass: never animate the opacity of a container around it (`glass-under-faded-ancestor`); fade an opaque
/// cover instead. Group neighbouring glass buttons in a `GlassEffectContainer`.
public struct GlassButtonStyle: ButtonStyle {
    public enum Variant: Sendable {
        case primary, secondary, success
    }

    public enum Size: Sendable {
        /// 18pt bold title
        case regular
        /// 14pt regular title; RN keeps the glass button's height
        case small
    }

    var variant: Variant
    var size: Size
    var tint: Color?

    @Environment(\.appTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// `tint` replaces the variant's color, like a `backgroundColor` passed to the RN button
    public init(variant: Variant = .primary, size: Size = .regular, tint: Color? = nil) {
        self.variant = variant
        self.size = size
        self.tint = tint
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(size == .small ? theme.buttonFont(size: 14, weight: .regular) : theme.buttonFont(size: 18))
            .foregroundStyle(theme.colors.whiteText)
            .multilineTextAlignment(.center)
            .dynamicTypeSize(...Typography.maxDynamicTypeSize)
            .padding(Spacing[4])
            .frame(maxWidth: .infinity, minHeight: 55 * min(max(Typography.fontScale(dynamicTypeSize), 1), 1.2))
            .glassSurface(tint: glassTint, interactive: isEnabled, in: .rect(cornerRadius: 16, style: .continuous))
    }

    private var glassTint: Color {
        if !isEnabled { return theme.colors.disabled.color }
        if let tint { return tint }
        return switch variant {
        case .primary: theme.colors.primary.color
        case .secondary: theme.colors.secondary.color
        case .success: theme.colors.success.color
        }
    }
}

extension ButtonStyle where Self == GlassButtonStyle {
    /// The app's main action button
    public static func themedGlass(_ variant: GlassButtonStyle.Variant = .primary, size: GlassButtonStyle.Size = .regular)
        -> GlassButtonStyle
    {
        GlassButtonStyle(variant: variant, size: size)
    }
}

extension View {
    /// Tinted Liquid Glass behind the view, interactive when tappable
    func glassSurface(tint: Color?, interactive: Bool, in shape: some Shape) -> some View {
        glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
    }
}

#Preview("Glass buttons") {
    ScrollView {
        GlassEffectContainer {
            VStack(spacing: Spacing[3]) {
                Button("Find routes") {}.buttonStyle(.themedGlass())
                Button("Start ride") {}.buttonStyle(.themedGlass(.success))
                Button("Later") {}.buttonStyle(.themedGlass(.secondary, size: .small))
                Button("Disabled") {}.buttonStyle(.themedGlass()).disabled(true)
                Button("Tel Aviv") {}.buttonStyle(.themedGlass()).appTheme(.telAviv, colorScheme: .automatic)
            }
            .padding()
        }
    }
    .background(SemanticColors.base.background)
}

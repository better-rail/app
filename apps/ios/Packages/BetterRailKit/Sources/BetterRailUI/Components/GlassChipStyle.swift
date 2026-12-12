import SwiftUI

/// RN's `Chip` (`components/chip/chip.tsx`): the system's glass button in a capsule, tinted and sized by its content,
/// so it presses like system glass.
///
/// Holds glass: never animate the opacity of a container around it (`glass-under-faded-ancestor`); fade an opaque
/// cover instead. Put a row of chips in a `GlassEffectContainer`.
public struct GlassChipStyle: PrimitiveButtonStyle {
    public enum Variant: Sendable {
        case `default`, primary, success
        /// Untinted, with a separator outline
        case transparent
    }

    var variant: Variant

    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(variant: Variant = .default) {
        self.variant = variant
    }

    @ViewBuilder public func makeBody(configuration: Configuration) -> some View {
        let insets = SystemGlassButton.insets(.small)
        let button = Button(role: configuration.role, action: configuration.trigger) {
            configuration.label
                // RN's padding follows the font scale: horizontally up to 1.5x, and a scaled 1pt vertically once it
                // grows; the system style's own padding comes off it
                .padding(.horizontal, Spacing[3] * min(fontScale, 1.5) - insets.width)
                .padding(.vertical, (fontScale > 1 ? fontScale : 0) - insets.height)
        }
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        if variant == .transparent {
            button
                .buttonStyle(.glass)
                .overlay { Capsule().strokeBorder(theme.colors.separator, lineWidth: 1).allowsHitTesting(false) }
        } else {
            button.buttonStyle(.glassProminent).tint(tint)
        }
    }

    private var fontScale: CGFloat { Typography.fontScale(dynamicTypeSize) }

    private var tint: Color? {
        switch variant {
        case .default: theme.colors.secondaryBackground.color
        case .primary: theme.colors.primary.color
        case .success: theme.colors.success.color
        case .transparent: nil
        }
    }
}

extension PrimitiveButtonStyle where Self == GlassChipStyle {
    public static func glassChip(_ variant: GlassChipStyle.Variant = .default) -> GlassChipStyle {
        GlassChipStyle(variant: variant)
    }
}

#Preview("Glass chips") {
    GlassEffectContainer {
        HStack(spacing: Spacing[2]) {
            Button {} label: { Label("Live ride", systemImage: "tram.fill").frame(height: 32) }
                .buttonStyle(.glassChip(.success))
            Button {} label: { Text(verbatim: "Voucher").frame(height: 32) }
                .buttonStyle(.glassChip(.primary))
            Button {} label: { Text(verbatim: "Today").frame(height: 32) }
                .buttonStyle(.glassChip())
            Button {} label: { Text(verbatim: "Filter").frame(height: 32) }
                .buttonStyle(.glassChip(.transparent))
        }
        .font(.heebo(14, weight: .medium))
        .padding()
    }
}

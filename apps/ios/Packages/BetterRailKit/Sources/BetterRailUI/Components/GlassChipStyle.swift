import SwiftUI

/// RN's `Chip` (`components/chip/chip.tsx`): a capsule of tinted, interactive glass sized by its content.
///
/// Holds glass: never animate the opacity of a container around it (`glass-under-faded-ancestor`); fade an opaque
/// cover instead. Put a row of chips in a `GlassEffectContainer`.
public struct GlassChipStyle: ButtonStyle {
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

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // RN pads 1pt more vertically once the text grows
            .padding(.horizontal, Spacing[3])
            .padding(.vertical, dynamicTypeSize > .large ? 1 : 0)
            .overlay {
                if variant == .transparent { Capsule().strokeBorder(theme.colors.separator, lineWidth: 1) }
            }
            .glassSurface(tint: tint, interactive: true, in: .capsule)
    }

    private var tint: Color? {
        switch variant {
        case .default: theme.colors.secondaryBackground.color
        case .primary: theme.colors.primary.color
        case .success: theme.colors.success.color
        case .transparent: nil
        }
    }
}

extension ButtonStyle where Self == GlassChipStyle {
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

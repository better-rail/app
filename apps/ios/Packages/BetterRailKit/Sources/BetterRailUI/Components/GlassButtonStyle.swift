import BetterRailKit
import SwiftUI

/// RN's `Button` (`components/button/button.tsx`) as the system's prominent glass button, tinted with the theme
/// color: at least 55pt tall (up to 66pt with Dynamic Type) and full width, with the theme's button font. The system
/// style gives it the glass press (the stretch and glow while held, the fluid release), which glass drawn behind a
/// custom style's label doesn't.
///
/// Holds glass: never animate the opacity of a container around it (`glass-under-faded-ancestor`); fade an opaque
/// cover instead. Group neighbouring glass buttons in a `GlassEffectContainer`.
public struct GlassButtonStyle: PrimitiveButtonStyle {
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

    @ViewBuilder public func makeBody(configuration: Configuration) -> some View {
        let minHeight = 55 * min(max(Typography.fontScale(dynamicTypeSize), 1), 1.2)
        let label = configuration.label
            .font(size == .small ? theme.buttonFont(size: 14, weight: .regular) : theme.buttonFont(size: 18))
            .foregroundStyle(theme.colors.whiteText)
            .multilineTextAlignment(.center)
            .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        if isEnabled {
            let insets = SystemGlassButton.insets(.regular)
            Button(role: configuration.role, action: configuration.trigger) {
                label
                    // RN's 16pt padding and minimum height, less what the system style adds around the label
                    .padding(.horizontal, Spacing[4] - insets.width)
                    .padding(.vertical, Spacing[4] - insets.height)
                    .frame(maxWidth: .infinity, minHeight: minHeight - 2 * insets.height)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.roundedRectangle(radius: 16))
            .controlSize(.regular)
            .tint(glassTint)
        } else {
            // The system draws a disabled glass button gray; RN keeps the theme's disabled color and white text.
            // Nothing presses it, so still glass does.
            Button(role: configuration.role, action: configuration.trigger) {
                label
                    .padding(Spacing[4])
                    .frame(maxWidth: .infinity, minHeight: minHeight)
                    .glassEffect(.regular.tint(glassTint), in: .rect(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(LabelButtonStyle())
        }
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

extension PrimitiveButtonStyle where Self == GlassButtonStyle {
    /// The app's main action button
    public static func themedGlass(_ variant: GlassButtonStyle.Variant = .primary, size: GlassButtonStyle.Size = .regular)
        -> GlassButtonStyle
    {
        GlassButtonStyle(variant: variant, size: size)
    }
}

/// A system glass button in `shape`, as big as its label: `.glassProminent` tinted with `tint`, or `.glass` without
/// one, so it presses like system glass (the stretch and glow while held, the fluid release). Disabled, it keeps the
/// tint as still glass, as RN's glass views do, where the system would draw it gray.
public struct TintedGlassButtonStyle: PrimitiveButtonStyle {
    public enum Shape: Sendable {
        case circle, capsule
        case roundedRectangle(CGFloat)

        var isCircle: Bool {
            if case .circle = self { true } else { false }
        }
    }

    let tint: Color?
    let shape: Shape

    @Environment(\.isEnabled) private var isEnabled

    public init(tint: Color?, shape: Shape) {
        self.tint = tint
        self.shape = shape
    }

    @ViewBuilder public func makeBody(configuration: Configuration) -> some View {
        let insets = SystemGlassButton.insets(.regular)
        // The label sets the size; the system style's padding comes off it (a circle pads evenly)
        let label = configuration.label
            .padding(.horizontal, -(shape.isCircle ? insets.height : insets.width))
            .padding(.vertical, -insets.height)
        if !isEnabled {
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label.glassEffect(.regular.tint(tint), in: glassShape)
            }
            .buttonStyle(LabelButtonStyle())
        } else if let tint {
            Button(role: configuration.role, action: configuration.trigger) { label }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(borderShape)
                .controlSize(.regular)
                .tint(tint)
        } else {
            Button(role: configuration.role, action: configuration.trigger) { label }
                .buttonStyle(.glass)
                .buttonBorderShape(borderShape)
                .controlSize(.regular)
        }
    }

    private var borderShape: ButtonBorderShape {
        switch shape {
        case .circle: .circle
        case .capsule: .capsule
        case .roundedRectangle(let radius): .roundedRectangle(radius: radius)
        }
    }

    private var glassShape: AnyShape {
        switch shape {
        case .circle: AnyShape(.circle)
        case .capsule: AnyShape(.capsule)
        case .roundedRectangle(let radius): AnyShape(.rect(cornerRadius: radius))
        }
    }
}

extension PrimitiveButtonStyle where Self == TintedGlassButtonStyle {
    /// A system glass button in `shape`, as big as its label
    public static func tintedGlass(_ tint: Color?, in shape: TintedGlassButtonStyle.Shape) -> TintedGlassButtonStyle {
        TintedGlassButtonStyle(tint: tint, shape: shape)
    }
}

/// Draws the label as it is, without the system's pressed or disabled dimming
private struct LabelButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// The system glass button styles (`.glass`, `.glassProminent`) pad the label by a fixed amount per control size; a
/// button sized like RN's takes it off its own padding.
public enum SystemGlassButton {
    /// The horizontal and vertical padding on each side, measured on iOS 27
    public static func insets(_ controlSize: ControlSize) -> CGSize {
        switch controlSize {
        case .mini, .small: CGSize(width: 10, height: 5)
        case .regular: CGSize(width: 12, height: 7)
        default: CGSize(width: 20, height: 15)
        }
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

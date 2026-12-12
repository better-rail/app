import BetterRailKit
import BetterRailUI
import SwiftUI

/// RN's flex row: children marked `.flex(_:)` share the width the others leave, in proportion (`flex: n`, a zero
/// basis); the others take their ideal width. Children are centered vertically.
struct FlexRow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let widths = widths(for: proposal.width, subviews)
        let height = zip(subviews, widths).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
            .max() ?? 0
        return CGSize(width: widths.reduce(0, +), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths(for: bounds.width, subviews)) {
            subview.place(
                at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                proposal: ProposedViewSize(width: width, height: nil))
            x += width
        }
    }

    private func widths(for width: CGFloat?, _ subviews: Subviews) -> [CGFloat] {
        let fixed = subviews.map { $0[FlexWeight.self] == nil ? $0.sizeThatFits(.unspecified).width : 0 }
        let total = subviews.compactMap { $0[FlexWeight.self] }.reduce(0, +)
        let remaining = max((width ?? fixed.reduce(0, +)) - fixed.reduce(0, +), 0)
        return zip(subviews, fixed).map { subview, fixed in
            subview[FlexWeight.self].map { total > 0 ? remaining * $0 / total : 0 } ?? fixed
        }
    }
}

/// The weight `.flex(_:)` gives a `FlexRow` child
private struct FlexWeight: LayoutValueKey {
    static let defaultValue: CGFloat? = nil
}

extension View {
    /// The child's `flex` weight in a `FlexRow`
    func flex(_ weight: CGFloat) -> some View {
        layoutValue(key: FlexWeight.self, value: weight)
    }

    /// RN's `maxFontSizeMultiplier`: Dynamic Type stops at the largest size within it
    func maxFontScale(_ multiplier: CGFloat) -> some View {
        dynamicTypeSize(...(DynamicTypeSize.allCases.last { Typography.fontScale($0) <= multiplier } ?? .large))
    }

    /// RN's `fontFamily: "System"` at a size that follows Dynamic Type
    func systemFont(size: CGFloat, weight: Font.Weight) -> some View {
        modifier(ScaledSystemFont(size: size, weight: weight))
    }
}

private struct ScaledSystemFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight

    init(size: CGFloat, weight: Font.Weight) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: .closest(to: size))
        self.weight = weight
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight))
    }
}

/// `use-route-colors.tsx`: the timeline's line and circle colors for a ride state.
enum RouteColors {
    static func line(_ state: RouteElementState, theme: AppTheme) -> DynamicColor {
        // Themes with their own colors tint the idle line and match the dots to the page; passed and in-progress keep
        // their ride status colors
        if state == .idle, theme.hasOwnColors { return theme.colors.primary.withAlpha(0x73) }
        return switch state {
        case .idle: DynamicColor(light: .argb(0x4A3C_3C43), dark: .argb(0x9954_5458))
        case .passed: DynamicColor(light: .argb(0xFF5C_AB61), dark: .argb(0xFF47_5A42))
        case .inProgress: DynamicColor(light: .argb(0xFFFF_9500), dark: .argb(0xFFE0_8A00))
        case .hidden: DynamicColor(.argb(0))
        }
    }

    static func circle(_ state: RouteElementState, theme: AppTheme) -> DynamicColor {
        if state == .idle, theme.hasOwnColors { return theme.colors.background }
        return switch state {
        case .idle: DynamicColor(light: .argb(0xFFF2_F2F7), dark: .argb(0xFF1C_1C1E))
        case .passed: DynamicColor(light: .argb(0xFFB0_E1A5), dark: .argb(0xFF69_8661))
        case .inProgress: DynamicColor(.argb(0xFFF5_AF00))
        case .hidden: DynamicColor(.argb(0))
        }
    }
}

extension DynamicColor {
    /// The same color at `alpha` (0–255); system colors keep theirs
    func withAlpha(_ alpha: UInt32) -> DynamicColor {
        func apply(_ token: ColorToken) -> ColorToken {
            if case .argb(let argb) = token { return .argb((argb & 0x00FF_FFFF) | (alpha << 24)) }
            return token
        }
        return DynamicColor(light: apply(light), dark: apply(dark))
    }
}

extension Stations {
    /// The station's name in `language`, or empty for one the app doesn't know (RN reads a missing name as "")
    func name(_ stationId: Int?, _ language: AppLanguage) -> String {
        stationId.flatMap { name(of: $0, in: language) } ?? ""
    }

    static let app = (try? Stations.bundled.get()) ?? Stations([])
}

/// Clips only the top edge: the content may still draw past the other edges, into the safe area
struct TopEdgeClip: Shape {
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX - 1000, y: rect.minY, width: rect.width + 2000, height: rect.height + 1000))
    }
}

/// react-native-share's `Share.open`: the system share sheet over whatever is on top, with the subject mail uses
@MainActor
enum ShareSheet {
    static func present(_ text: String, subject: String) {
        guard let top = InAppBrowser.topViewController() else { return }
        let controller = UIActivityViewController(
            activityItems: [Item(text: text, subject: subject)], applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = top.view
        top.present(controller, animated: true)
    }

    private final class Item: NSObject, UIActivityItemSource {
        let text: String
        let subject: String

        init(text: String, subject: String) {
            self.text = text
            self.subject = subject
        }

        func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { text }

        func activityViewController(
            _ controller: UIActivityViewController, itemForActivityType type: UIActivity.ActivityType?
        ) -> Any? { text }

        func activityViewController(
            _ controller: UIActivityViewController, subjectForActivityType type: UIActivity.ActivityType?
        ) -> String { subject }
    }
}

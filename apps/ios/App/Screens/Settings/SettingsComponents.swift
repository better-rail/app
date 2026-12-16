import BetterRailKit
import BetterRailUI
import SwiftUI

// The settings stack's building blocks: `settings-styles.tsx`, `settings-box.tsx` and `menu-picker.ios.tsx`.

/// A settings page (`Screen preset="scroll"`): the page color, padded 16pt at the top and sides.
struct SettingsPage<Content: View>: View {
    /// Privacy and About pad the bottom too
    var padsBottom = false
    /// The appearance page previews the theme's background behind its content
    var showsThemeBackground = false
    /// At least as tall as the screen, so a `Spacer` in the content pushes what follows it to the bottom
    var fillsHeight = false
    @ViewBuilder var content: Content

    @Environment(\.appTheme) private var theme
    @State private var viewportHeight: CGFloat = 0

    var body: some View {
        let verticalPadding = Spacing[4] + (padsBottom ? Spacing[4] : 0)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(minHeight: fillsHeight ? max(0, viewportHeight - verticalPadding) : nil, alignment: .top)
                .padding([.top, .horizontal], Spacing[4])
                .padding(.bottom, padsBottom ? Spacing[4] : 0)
                .background { ThemeBackground(isVisible: showsThemeBackground, fade: .uniform) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewportHeight = $0 }
        .background(theme.colors.background)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
    }
}

/// `settingsStyles.group`: rows on the secondary background, 16pt corners, a hairline shadow, 16pt below.
struct SettingsGroup<Content: View>: View {
    @ViewBuilder var content: Content

    @Environment(\.appTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity)
            .background(theme.colors.secondaryBackground, in: shape)
            .clipShape(shape)
            .shadow(color: theme.colors.dim.color.opacity(0.2), radius: 0.25)
            .padding(.bottom, Spacing[4])
    }
}

/// A group's caption (`groupTitle`): the subheading font in the label color, inset 12pt.
struct SettingsGroupTitle: View {
    let text: String
    var bottomPadding: CGFloat = 0

    @Environment(\.appTheme) private var theme

    var body: some View {
        Text(text)
            .font(theme.subheadingFont(size: 16, weight: .semibold))
            .foregroundStyle(theme.colors.label)
            .padding(.leading, Spacing[3])
            .padding(.bottom, bottomPadding)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The 1pt line `SettingBox` draws above every row but a group's first; under an icon row it starts at the title.
struct SettingsRowSeparator: View {
    var leadingInset: CGFloat = 0

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(colorScheme == .dark ? theme.colors.inputPlaceholderBackground : theme.colors.background)
            .frame(height: 1)
            .padding(.leading, leadingInset)
            .accessibilityHidden(true)
    }
}

/// A row's icon: a white SF Symbol on a rounded square in its color, as in the iOS Settings app
struct SettingsIcon: Hashable {
    let symbol: String
    let color: Color
}

struct SettingsIconTile: View {
    let icon: SettingsIcon
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 29

    init(_ icon: SettingsIcon, size: CGFloat = 29) {
        self.icon = icon
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        Image(systemName: icon.symbol)
            .font(.system(size: size * 0.52, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(icon.color.gradient, in: .rect(cornerRadius: size * 0.26, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension SettingsIcon {
    /// Where an icon row's separator starts: the row's 12pt padding, the tile and the gap after it
    static let separatorInset: CGFloat = 12 + 29 + 12
}

/// What a settings row shows at its end
enum SettingRowTrailing: Equatable {
    case none, chevron, checkmark, externalLink
}

/// `SettingBox`: an emoji, the title and an optional trailing mark, highlighted while pressed.
struct SettingRow<Accessory: View>: View {
    let title: String
    var icon: SettingsIcon?
    /// The current value, dimmed before the trailing mark
    var detail: String?
    var isFirst = false
    var trailing = SettingRowTrailing.none
    /// The page shown beside the split settings list
    var isSelected = false
    var identifier: String?
    var accessibilityValue: String?
    let action: () -> Void
    /// Shown at the row's end, before the trailing mark
    @ViewBuilder var accessory: Accessory

    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            if !isFirst { SettingsRowSeparator(leadingInset: icon == nil ? 0 : SettingsIcon.separatorInset) }
            Button(action: action) {
                SettingRowLabel(title: title, icon: icon) {
                    if let detail {
                        Text(detail)
                            .font(theme.labelFont(size: 16.5))
                            .foregroundStyle(theme.colors.dim)
                            .lineLimit(1)
                            .padding(.trailing, Spacing[2])
                    }
                    accessory
                    SettingRowTrailingMark(trailing: trailing)
                }
            }
            .buttonStyle(SettingRowButtonStyle(isSelected: isSelected))
            .accessibilityAddTraits(trailing == .checkmark || isSelected ? .isSelected : [])
            .accessibilityValue(accessibilityValue ?? "")
            .accessibilityIdentifier(identifier.map { trailing == .checkmark ? "\($0)-selected" : $0 } ?? "")
        }
    }
}

extension SettingRow where Accessory == EmptyView {
    init(
        title: String, icon: SettingsIcon? = nil, detail: String? = nil, isFirst: Bool = false,
        trailing: SettingRowTrailing = .none, isSelected: Bool = false, identifier: String? = nil,
        action: @escaping () -> Void
    ) {
        self.init(
            title: title, icon: icon, detail: detail, isFirst: isFirst, trailing: trailing,
            isSelected: isSelected, identifier: identifier, action: action, accessory: { EmptyView() })
    }
}

/// `SettingBox` with `toggle`: tapping anywhere on the row flips the switch.
struct SettingToggleRow: View {
    let title: String
    var icon: SettingsIcon?
    var isFirst = false
    var identifier: String?
    @Binding var isOn: Bool

    var body: some View {
        VStack(spacing: 0) {
            if !isFirst { SettingsRowSeparator(leadingInset: icon == nil ? 0 : SettingsIcon.separatorInset) }
            Button { isOn.toggle() } label: {
                SettingRowLabel(title: title, icon: icon) {
                    Toggle(title, isOn: $isOn)
                        .labelsHidden()
                        // RN's Switch keeps the system green, not the screen's tint
                        .tint(Color(uiColor: .systemGreen))
                        .padding(.trailing, Spacing[4])
                }
            }
            .buttonStyle(SettingRowButtonStyle())
            .accessibilityRepresentation { Toggle(title, isOn: $isOn) }
            .accessibilityIdentifier(identifier.map { "\($0)-\(isOn ? "on" : "off")" } ?? "")
        }
    }
}

/// The row's content: 16 × 12 padding and a wrapping title (after the icon tile, 12pt from it), then the trailing views
struct SettingRowLabel<Trailing: View>: View {
    let title: String
    let icon: SettingsIcon?
    @ViewBuilder var trailing: Trailing

    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: Spacing[3]) {
                if let icon { SettingsIconTile(icon) }
                Text(title)
                    .font(theme.labelFont(size: 16.5))
                    .foregroundStyle(theme.colors.text)
                    .multilineTextAlignment(.leading)
                .padding(.leading, icon == nil ? Spacing[2] : 0)
            }
            .padding(.trailing, Spacing[2])
            Spacer(minLength: 0)
            trailing
        }
        .padding(.vertical, icon == nil ? 16 : 11)
        .padding(.horizontal, 12)
        .contentShape(.rect)
    }
}

/// The chevron, checkmark or external-link mark, as `SettingBox` draws them. The forward symbols mirror in RTL.
struct SettingRowTrailingMark: View {
    let trailing: SettingRowTrailing

    @Environment(\.appTheme) private var theme

    var body: some View {
        switch trailing {
        case .none:
            EmptyView()
        case .chevron:
            Image(systemName: "chevron.forward")
                .resizable()
                .scaledToFit()
                .fontWeight(.medium)
                .frame(width: 8, height: 16)
                .foregroundStyle(theme.colors.dim)
                .opacity(0.6)
                .padding(.trailing, Spacing[2])
                .accessibilityHidden(true)
        case .checkmark:
            Image(systemName: "checkmark")
                .resizable()
                .scaledToFit()
                .fontWeight(.medium)
                // checkmark.png's thin glyph fills 14pt of its 19.5pt box
                .frame(width: 14.5, height: 14.5)
                .frame(width: 19.5, height: 19.5)
                .foregroundStyle(theme.colors.accentText)
                .padding(.trailing, Spacing[1])
                .accessibilityHidden(true)
        case .externalLink:
            Image(systemName: "arrow.up.forward.square")
                .resizable()
                .scaledToFit()
                .fontWeight(.medium)
                .frame(width: 18, height: 18)
                .frame(width: 19.5, height: 19.5)
                .foregroundStyle(theme.colors.dim)
                .opacity(0.45)
                .padding(.trailing, Spacing[1])
                .accessibilityHidden(true)
        }
    }
}

/// `TouchableHighlight`'s underlay: the input placeholder color while pressed, and on the split list's selected page
struct SettingRowButtonStyle: ButtonStyle {
    var isSelected = false

    @Environment(\.appTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        // An explicit rectangle: a bare style fill takes the container's rounded shape, rounding a row's inner corners
        configuration.label
            .background {
                Rectangle().fill(
                    configuration.isPressed || isSelected ? theme.colors.inputPlaceholderBackground : theme.colors.transparent)
            }
    }
}

/// `MenuPicker` (iOS): the label and its value, which opens a menu of the options. Themes with their own accent tint
/// the menu; the classic look keeps the system blue.
struct SettingsMenuPickerRow<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let options: [(value: Value, label: String)]
    var identifier: String?

    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            Text(label)
                .font(theme.labelFont(size: 16.5))
                .foregroundStyle(theme.colors.text)
                .padding(.trailing, Spacing[2])
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Picker(label, selection: $selection) {
                ForEach(options, id: \.value) { option in
                    Text(option.label).tag(option.value)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            // Explicit: the menu's UIKit label would take the stack's label-colored bar tint
            .tint(theme.hasOwnColors ? theme.colors.accentText.color : .blue)
            .accessibilityIdentifier(identifier ?? "")
        }
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .frame(minHeight: 52)
    }
}

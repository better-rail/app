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
    @ViewBuilder var content: Content

    @Environment(\.appTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding([.top, .horizontal], Spacing[4])
                .padding(.bottom, padsBottom ? Spacing[4] : 0)
                .background { ThemeBackground(isVisible: showsThemeBackground, fade: .uniform) }
        }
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

/// The 1pt line `SettingBox` draws above every row but a group's first.
struct SettingsRowSeparator: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(colorScheme == .dark ? theme.colors.inputPlaceholderBackground : theme.colors.background)
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

/// What a settings row shows at its end
enum SettingRowTrailing: Equatable {
    case none, chevron, checkmark, externalLink
}

/// `SettingBox`: an emoji, the title and an optional trailing mark, highlighted while pressed.
struct SettingRow<Accessory: View>: View {
    let title: String
    var icon: String?
    var isFirst = false
    var trailing = SettingRowTrailing.none
    var identifier: String?
    var accessibilityValue: String?
    let action: () -> Void
    /// Shown at the row's end, before the trailing mark
    @ViewBuilder var accessory: Accessory

    var body: some View {
        VStack(spacing: 0) {
            if !isFirst { SettingsRowSeparator() }
            Button(action: action) {
                SettingRowLabel(title: title, icon: icon) {
                    accessory
                    SettingRowTrailingMark(trailing: trailing)
                }
            }
            .buttonStyle(SettingRowButtonStyle())
            .accessibilityAddTraits(trailing == .checkmark ? .isSelected : [])
            .accessibilityValue(accessibilityValue ?? "")
            .accessibilityIdentifier(identifier.map { trailing == .checkmark ? "\($0)-selected" : $0 } ?? "")
        }
    }
}

extension SettingRow where Accessory == EmptyView {
    init(
        title: String, icon: String? = nil, isFirst: Bool = false, trailing: SettingRowTrailing = .none,
        identifier: String? = nil, action: @escaping () -> Void
    ) {
        self.init(
            title: title, icon: icon, isFirst: isFirst, trailing: trailing, identifier: identifier, action: action,
            accessory: { EmptyView() })
    }
}

/// `SettingBox` with `toggle`: tapping anywhere on the row flips the switch.
struct SettingToggleRow: View {
    let title: String
    var icon: String?
    var isFirst = false
    var identifier: String?
    @Binding var isOn: Bool

    var body: some View {
        VStack(spacing: 0) {
            if !isFirst { SettingsRowSeparator() }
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

/// The row's content: 16 × 12 padding, the emoji and a wrapping title, then the trailing views
struct SettingRowLabel<Trailing: View>: View {
    let title: String
    let icon: String?
    @ViewBuilder var trailing: Trailing

    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                if let icon {
                    // In Heebo, whose taller line sets RN's row height
                    Text(verbatim: icon)
                        .font(.heebo(18))
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(theme.labelFont(size: 16.5))
                    .foregroundStyle(theme.colors.text)
                    .multilineTextAlignment(.leading)
                    .padding(.leading, Spacing[2])
            }
            .padding(.trailing, Spacing[2])
            Spacer(minLength: 0)
            trailing
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 12)
        .contentShape(.rect)
    }
}

/// The chevron, checkmark or external-link glyph, as `SettingBox` draws them
struct SettingRowTrailingMark: View {
    let trailing: SettingRowTrailing

    @Environment(\.appTheme) private var theme
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        let isRTL = layoutDirection == .rightToLeft
        switch trailing {
        case .none:
            EmptyView()
        case .chevron:
            // The glyph points left, the way forward in Hebrew
            Glyph.chevron.image
                .resizable()
                .frame(width: 8, height: 16)
                .foregroundStyle(theme.colors.dim)
                .opacity(0.6)
                .scaleEffect(x: isRTL ? 1 : -1)
                .padding(.trailing, Spacing[2])
                .accessibilityHidden(true)
        case .checkmark:
            Glyph.checkmark.image
                .resizable()
                .frame(width: 19.5, height: 19.5)
                .foregroundStyle(theme.colors.accentText)
                .padding(.trailing, Spacing[1])
                .accessibilityHidden(true)
        case .externalLink:
            Glyph.externalLink.image
                .resizable()
                .frame(width: 19.5, height: 19.5)
                .foregroundStyle(theme.colors.dim)
                .opacity(0.45)
                .rotationEffect(.degrees(isRTL ? 0 : 90))
                .padding(.trailing, Spacing[1])
                .accessibilityHidden(true)
        }
    }
}

/// `TouchableHighlight`'s underlay: the input placeholder color while pressed
struct SettingRowButtonStyle: ButtonStyle {
    @Environment(\.appTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? theme.colors.inputPlaceholderBackground : theme.colors.transparent)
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

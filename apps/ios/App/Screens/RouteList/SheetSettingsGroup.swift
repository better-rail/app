import BetterRailKit
import BetterRailUI
import SwiftUI

/// `settingsStyles.group` on Liquid Glass: rows on the secondary background, 16pt continuous corners, a faint outline
/// shadow. Rows are separated by a 1pt line in the screen's background color.
struct SheetSettingsGroup<Content: View>: View {
    @ViewBuilder var content: Content

    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background(theme.colors.secondaryBackground, in: .rect(cornerRadius: 16, style: .continuous))
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
        .shadow(color: theme.colors.dim.color.opacity(0.2), radius: 0.25)
        .padding(.bottom, Spacing[4])
    }
}

/// `SettingBox` with a switch or a checkmark (`settings-box.tsx`)
struct SheetSettingsRow: View {
    enum Accessory {
        case toggle(Binding<Bool>)
        case checkmark(Bool)
    }

    let title: String
    let accessory: Accessory
    var isFirst = false
    var action: () -> Void = {}

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button {
            if case .toggle(let isOn) = accessory { isOn.wrappedValue.toggle() } else { action() }
        } label: {
            HStack(spacing: 0) {
                Text(title)
                    .font(theme.labelFont(size: 16.5))
                    .foregroundStyle(theme.colors.text)
                    .multilineTextAlignment(.leading)
                    .padding(.leading, Spacing[2])
                    .padding(.trailing, Spacing[2])
                Spacer(minLength: 0)
                switch accessory {
                case .toggle(let isOn):
                    Toggle("", isOn: isOn)
                        .labelsHidden()
                        .tint(Color(uiColor: .systemGreen))
                        .padding(.trailing, Spacing[4])
                case .checkmark(let checked):
                    if checked {
                        Image(systemName: "checkmark")
                            .resizable()
                            .scaledToFit()
                            .fontWeight(.medium)
                            // checkmark.png's thin glyph fills 14pt of its 19.5pt box
                            .frame(width: 14.5, height: 14.5)
                            .frame(width: 19.5, height: 19.5)
                            .foregroundStyle(theme.colors.accentText)
                            .padding(.trailing, Spacing[1])
                    }
                }
            }
            .dynamicTypeSize(...Typography.maxDynamicTypeSize)
            .padding(.vertical, 16)
            .padding(.horizontal, 12)
            .frame(minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(HighlightButtonStyle())
        .overlay(alignment: .top) {
            if !isFirst {
                Rectangle()
                    .fill(colorScheme == .dark ? theme.colors.inputPlaceholderBackground : theme.colors.background)
                    .frame(height: 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .modifier(RowAccessibility(accessory: accessory))
    }
}

private struct RowAccessibility: ViewModifier {
    let accessory: SheetSettingsRow.Accessory

    func body(content: Content) -> some View {
        switch accessory {
        case .toggle(let isOn):
            content
                .accessibilityValue(isOn.wrappedValue ? "1" : "0")
                .accessibilityAddTraits(.isToggle)
        case .checkmark(let checked):
            content.accessibilityAddTraits(checked ? [.isButton, .isSelected] : .isButton)
        }
    }
}

/// `TouchableHighlight`: the input placeholder color under the row while pressed
private struct HighlightButtonStyle: ButtonStyle {
    @Environment(\.appTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        // An explicit rectangle: a bare style fill takes the container's rounded shape, rounding a row's inner corners
        configuration.label
            .background {
                Rectangle().fill(configuration.isPressed ? theme.colors.inputPlaceholderBackground.color : .clear)
            }
    }
}

/// A form sheet's title (24pt bold, as RN's sheets set it)
struct SheetTitle: View {
    let text: String

    @Environment(\.appTheme) private var theme

    var body: some View {
        Text(text)
            .font(.heebo(24, weight: .bold))
            .foregroundStyle(theme.colors.text)
            .dynamicTypeSize(...Typography.maxDynamicTypeSize)
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

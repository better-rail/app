import BetterRailKit
import BetterRailUI
import SwiftUI

/// `station-list-item.tsx`: a station row: its photo (checked when selected), its name, what it is set to, and a menu
/// of what can be changed. The edit button sits beside the row's own button rather than inside it, so a screen reader
/// reaches both.
struct StationListItem<MenuItems: View>: View {
    let stationId: String
    let title: String
    var subtitle: String?
    /// nil for a plain row; a checkbox otherwise
    var isSelected: Bool?
    var identifier: String?
    let action: () -> Void
    /// Shown behind an edit button at the end of the row, as a menu
    @ViewBuilder var menu: MenuItems

    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: Spacing[3]) {
            Button(action: action) {
                HStack(spacing: Spacing[3]) {
                    photo
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.heebo(17, weight: .medium))
                            .foregroundStyle(theme.colors.text)
                            .lineLimit(1)
                        if let subtitle {
                            Text(subtitle).font(.heebo(14)).foregroundStyle(theme.colors.label).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(ScaleButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([title, subtitle].compactMap(\.self).joined(separator: ", "))
            .accessibilityAddTraits(isSelected == true ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier(identifier ?? "station-list-item")

            if MenuItems.self != EmptyView.self {
                Menu {
                    menu
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.blue)
                        .frame(width: 40, height: 40)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
                .accessibilityLabel(Localized.string("stationAlerts.edit"))
                .accessibilityIdentifier((identifier ?? "station-list-item") + "-edit")
            }
        }
        .padding(.vertical, Spacing[3])
        .padding(.leading, Spacing[3])
        .padding(.trailing, 10)
        .background(theme.colors.secondaryBackground, in: .rect(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.1), radius: 0.5)
    }

    /// The station's photo on a disc; blurred under a check while selected
    private var photo: some View {
        StationPhoto(stationId: stationId)
            .frame(width: 40, height: 40)
            .blur(radius: isSelected == true ? 3 : 0)
            .clipShape(.circle)
            .overlay {
                if isSelected == true {
                    Circle().strokeBorder(theme.colors.primary, lineWidth: 3)
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.4), radius: 2)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .shadow(color: .black.opacity(0.2), radius: 1.5)
            .animation(.easeOut(duration: 0.15), value: isSelected)
            .accessibilityHidden(true)
    }
}

extension StationListItem where MenuItems == EmptyView {
    init(
        stationId: String, title: String, subtitle: String? = nil, isSelected: Bool? = nil, identifier: String? = nil,
        action: @escaping () -> Void
    ) {
        self.init(
            stationId: stationId, title: title, subtitle: subtitle, isSelected: isSelected, identifier: identifier,
            action: action
        ) { EmptyView() }
    }
}

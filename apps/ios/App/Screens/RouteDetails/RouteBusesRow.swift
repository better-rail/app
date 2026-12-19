import BetterRailKit
import BetterRailUI
import SwiftUI

/// The buses leaving the destination station: an inset group under its own title, as the settings are. The title
/// opens the departure board; the group holds the next departure of each line the rider starred there. Before any are starred, it asks the rider to choose. When no bus leaves then,
/// or the times aren't out yet, it says so instead, and opens nothing. RN has no such section.
struct RouteBusesRow: View {
    let summary: BusSummary
    /// Opens the board, on the tapped line if any
    let onOpen: (String?) -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock

    var body: some View {
        switch summary {
        case .hidden:
            EmptyView()
        case .later, .none:
            section {
                header(showsAll: false)
                group { caption(summary == .later ? "buses.row.later" : "buses.row.none") }
            }
            .accessibilityElement(children: .combine)
            .transition(.opacity)
        case .departures(let next, let favorites):
            section {
                Button { onOpen(nil) } label: { header(showsAll: favorites > 0).contentShape(.rect) }
                    .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(NativeStrings.string("buses.title"))
                    .accessibilityHint(NativeStrings.string("buses.row.hint"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("route-buses")
                group {
                    if favorites == 0 {
                        choose
                    } else if next.isEmpty {
                        caption("buses.row.noFavorites")
                    } else {
                        ForEach(Array(next.enumerated()), id: \.element.id) { index, row in
                            Button { onOpen(row.line.id) } label: {
                                BusRow(row: row)
                                    .padding(.horizontal, Spacing[3])
                                    .overlay(alignment: .top) {
                                        if index > 0 { BusSeparator().padding(.leading, Spacing[3]) }
                                    }
                                    .contentShape(.rect)
                            }
                            .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(BusRowText.spoken(row, uses12HourClock: uses12HourClock))
                            .accessibilityHint(NativeStrings.string("buses.row.hint"))
                            .accessibilityAddTraits(.isButton)
                            .accessibilityIdentifier("route-bus-\(row.line.id)")
                        }
                    }
                }
            }
            .transition(.opacity)
        }
    }

    private func section(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing[4])
            .padding(.top, Spacing[4])
    }

    private func group(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.colors.secondaryBackground, in: .rect(cornerRadius: 16, style: .continuous))
    }

    /// The title, and a link to the whole board once the group holds only the rider's lines
    private func header(showsAll: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(NativeStrings.string("buses.title"))
                .font(theme.subheadingFont(size: 17))
                .foregroundStyle(theme.colors.text)
            Spacer(minLength: Spacing[3])
            if showsAll {
                Text(NativeStrings.string("buses.row.all"))
                    .font(theme.labelFont(size: 15))
                    .foregroundStyle(theme.colors.accentText)
            }
        }
        .padding(.horizontal, Spacing[1])
        .padding(.bottom, Spacing[2])
        .frame(minHeight: 36)
    }

    private func caption(_ key: String) -> some View {
        Text(NativeStrings.string(key))
            .font(theme.labelFont(size: 14.5))
            .foregroundStyle(theme.colors.label)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Spacing[3])
            .padding(.vertical, Spacing[3])
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Before any line is starred: opens the board, where they are starred
    private var choose: some View {
        Button { onOpen(nil) } label: {
            HStack(spacing: Spacing[2]) {
                Text(NativeStrings.string("buses.row.choose")).font(theme.labelFont(size: 16))
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.colors.label)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(theme.colors.text)
            .padding(.horizontal, Spacing[3])
            .frame(minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
        .accessibilityIdentifier("route-buses-choose")
    }
}

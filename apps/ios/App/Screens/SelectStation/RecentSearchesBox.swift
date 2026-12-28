import BetterRailKit
import BetterRailUI
import SwiftUI

/// `recent-searches-box.tsx`: up to six recently picked stations in a horizontal row, or the search instructions
/// before the first pick. Each photo's context menu hides it.
struct RecentSearchesBox: View {
    /// Most recent first
    let stations: [Station]
    var onPick: (Station) -> Void = { _ in }
    var onHide: (Station) -> Void = { _ in }

    @Environment(\.appTheme) private var theme
    @Environment(\.stationPickerMargin) private var margin

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: Localized.string("selectStation.recentSearches"))
            if stations.isEmpty {
                placeholder
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: Spacing[3]) {
                        ForEach(stations) { station in
                            RecentStationEntry(station: station, onPick: { onPick(station) }, onHide: { onHide(station) })
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.top, Spacing[3])
                }
                .contentMargins(.leading, margin, for: .scrollContent)
                .contentMargins(.trailing, Spacing[4], for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }

    private var placeholder: some View {
        VStack(spacing: Spacing[2]) {
            Image(systemName: "magnifyingglass")
                .resizable()
                .scaledToFit()
                // search.png draws its glyph 46pt wide inside its 57.5pt box
                .frame(width: 47, height: 47)
                .frame(width: 57.5, height: 57.5)
                .foregroundStyle(theme.colors.dim)
                .opacity(0.8)
                .accessibilityHidden(true)
            Text(Localized.string("selectStation.instructions"))
                .font(theme.labelFont(size: 16))
                .foregroundStyle(theme.colors.dim)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 220)
                .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Spacing[3])
    }
}

/// `station-search-entry.tsx`: the station's photo and name.
private struct RecentStationEntry: View {
    let station: Station
    var onPick: () -> Void
    var onHide: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let name = station.name(in: language)
        Button(action: onPick) {
            VStack(spacing: Spacing[1]) {
                StationPhoto(stationId: station.id)
                    .frame(width: 175, height: 125)
                    .clipShape(.rect(cornerRadius: 10, style: .continuous))
                    .background(theme.colors.inputPlaceholderBackground, in: .rect(cornerRadius: 10, style: .continuous))
                    .shadow(color: .black.opacity(colorScheme == .light ? 0.15 : 0), radius: 1.5)
                    .contentShape(.rect(cornerRadius: 10, style: .continuous))
                    .contentShape(.contextMenuPreview, .rect(cornerRadius: 10, style: .continuous))
                    .contextMenu {
                        Section(name) {
                            Button(Localized.string("selectStation.hide"), systemImage: "eye.slash", role: .destructive, action: onHide)
                                .tint(.red)  // The screen's accent tint would otherwise color the icon
                        }
                    }
                Text(name)
                    .font(theme.subheadingFont(size: 16, weight: .regular))
                    .foregroundStyle(theme.colors.text)
                    .dynamicTypeSize(...Typography.maxDynamicTypeSize)
            }
        }
        .buttonStyle(.unstyled)  // The context menu owns the long press; the system lift is the press feedback, as in RN
        .accessibilityLabel(name)
        .accessibilityIdentifier("recent-station-\(station.id)")
    }
}

/// The recents' and favorites' title row, over a hairline.
struct SectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    @Environment(\.appTheme) private var theme
    @Environment(\.stationPickerMargin) private var margin

    var body: some View {
        HStack {
            Text(title)
                .font(theme.subheadingFont(size: 16, weight: .medium))
                .foregroundStyle(theme.colors.text)
                .opacity(0.8)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .padding(.bottom, Spacing[1])
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.colors.inputPlaceholderBackground).frame(height: 0.5)
        }
        .padding(.horizontal, margin)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}

#Preview("Recent searches") {
    let stations = try! Stations.current.get()
    VStack(spacing: Spacing[5]) {
        RecentSearchesBox(stations: ["3700", "680", "2300", "4600"].compactMap { stations[$0] })
        RecentSearchesBox(stations: [])
    }
    .appLanguage(.hebrew)
}

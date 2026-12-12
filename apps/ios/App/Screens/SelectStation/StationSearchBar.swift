import BetterRailUI
import SwiftUI

/// `search-input.tsx` and the row around it (`select-station-screen.tsx`): the search field (not in the change-station
/// picker), Cancel, and the "train starts here" info button.
struct StationSearchBar: View {
    @Binding var searchTerm: String
    var showsSearch = true
    var autoFocus = false
    var showsTrainStartInfo = false
    var onCancel: () -> Void = {}
    var onTrainStartInfo: () -> Void = {}

    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            if showsSearch { searchField }
            Button(action: onCancel) {
                Text(Localized.string("common.cancel"))
                    .font(theme.buttonFont(size: 16, weight: .regular))
                    .foregroundStyle(theme.colors.link)
                    .dynamicTypeSize(...Typography.maxDynamicTypeSize)
            }
            .buttonStyle(PressedOpacityButtonStyle(opacity: 0.4))
            .padding(.leading, Spacing[3])
            .accessibilityIdentifier("cancel-station-selection")

            if showsTrainStartInfo {
                Spacer(minLength: 0)
                Button(action: onTrainStartInfo) {
                    Image(systemName: "info.circle")
                        .resizable()
                        .frame(width: 24, height: 24)
                        .foregroundStyle(theme.colors.link)
                        .padding(12)
                        .contentShape(.rect)
                }
                .buttonStyle(PressedOpacityButtonStyle(opacity: 0.4))
                .padding(-12)
                .accessibilityLabel(Localized.string("routeDetails.trainStartsHereInfoTitle"))
                .accessibilityIdentifier("train-start-info-button")
            }
        }
        .padding(.horizontal, Spacing[3])
        .padding(.bottom, Spacing[3])
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.colors.background)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.colors.dimmer).frame(height: 0.75)
        }
        .task {
            // After the cover's slide starts, or the keyboard's own animation can stutter it
            guard autoFocus else { return }
            try? await Task.sleep(for: .milliseconds(150))
            isFocused = true
        }
    }

    private var scale: CGFloat { Typography.fontScale(dynamicTypeSize) }

    private var searchField: some View {
        HStack(spacing: 0) {
            // search.png's thin glyph fills 14pt of its 18pt box
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15.5 * scale, weight: .light))
                .frame(width: 18 * scale, height: 18 * scale)
                .foregroundStyle(theme.colors.dim)
                .padding(.trailing, Spacing[1] + 2)
                .accessibilityHidden(true)
            TextField(
                "", text: $searchTerm,
                prompt: Text(Localized.string("selectStation.placeholder")).foregroundStyle(theme.colors.dim)
            )
            .font(theme.labelFont(size: 14))
            .foregroundStyle(theme.colors.text)
            .autocorrectionDisabled()
            .focused($isFocused)
            .accessibilityIdentifier("station-search-input")

            if !searchTerm.isEmpty {
                Button {
                    searchTerm = ""
                } label: {
                    // dismiss.png's circle fills 16pt of its 20pt box
                    Image(systemName: "xmark.circle.fill")
                        .resizable()
                        .frame(width: 16 * scale, height: 16 * scale)
                        .frame(width: 20 * scale, height: 20 * scale)
                        .foregroundStyle(theme.colors.dim)
                        .opacity(0.7)
                }
                .buttonStyle(.unstyled)
                .accessibilityLabel(Localized.string("common.dismiss"))
            }
        }
        .padding(.leading, Spacing[3])
        .padding(.trailing, Spacing[2])
        .padding(.vertical, Spacing[3])
        .background(theme.colors.dimmer, in: .rect(cornerRadius: 8))
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
    }
}

#Preview("Search bar") {
    @Previewable @State var term = ""
    VStack(spacing: 0) {
        StationSearchBar(searchTerm: $term)
        StationSearchBar(searchTerm: .constant("תל"))
        StationSearchBar(searchTerm: $term, showsSearch: false, showsTrainStartInfo: true)
        Spacer()
    }
    .appLanguage(.english)
}

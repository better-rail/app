import BetterRailKit
import BetterRailUI
import SwiftUI

/// `route-list-error.tsx`: no connection, or a failed request. No retry button: the newest day polls every minute and
/// refetches on reconnect, as RN's does.
struct RouteListError: View {
    enum Kind {
        case noInternet, requestError
    }

    let kind: Kind

    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: kind == .noInternet ? "wifi.slash" : "info.circle.fill")
                .resizable()
                .scaledToFit()
                .frame(width: 45, height: kind == .noInternet ? 36 : 45)
                .foregroundStyle(theme.colors.dim)
                .opacity(0.75)
                .padding(.bottom, Spacing[4])
                .accessibilityHidden(true)
            Text(Localized.string(kind == .noInternet ? "routes.noInternetConnection" : "routes.routesError"))
                .textPreset(.default)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, Spacing[5])
        .padding(.top, Spacing[8])
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// `no-trains-found-msg.tsx`. The rail service updates under it are behind a kill switch (`HIDE_RAIL_SERVICE_UPDATES`).
struct NoTrainsFoundMessage: View {
    let sameStations: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                SearchGlyph()
                Text(Localized.string(sameStations ? "routes.sameStationsMessage" : "routes.noTrainsFound"))
                    .textPreset(.default)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, Spacing[2])
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Spacing[4])
            .padding(.bottom, 250)
        }
        .padding(.top, Spacing[4])
    }
}

/// `filtered-trains-message.tsx`: the filters hid every train; offers to lift the filter that did.
struct FilteredTrainsMessage: View {
    let maxChanges: Int?
    /// Trains within the change limit exist, but they're all slow
    let onlySlowTrains: Bool
    let onShowAll: () -> Void

    @Environment(\.appTheme) private var theme
    @State private var taps = 0

    var body: some View {
        VStack(spacing: 0) {
            SearchGlyph()
            Text(Localized.string(textKey))
                .textPreset(.default)
                .multilineTextAlignment(.center)
                .padding(.bottom, Spacing[4])
            Button {
                taps += 1
                onShowAll()
            } label: {
                Text(Localized.string(onlySlowTrains ? "routes.showSlowTrains" : "routes.showAllTrains"))
                    .font(.heebo(16))
                    .foregroundStyle(theme.colors.whiteText)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, Spacing[2])
            }
            .buttonStyle(.glassChip(.primary))
            .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        }
        .padding(.horizontal, Spacing[5])
        .padding(.bottom, Spacing[8] * 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .haptic(.impactLight, trigger: taps)
    }

    private var textKey: String {
        if onlySlowTrains { return "routes.onlySlowTrainsFound" }
        return maxChanges == 0 ? "routes.noDirectTrainsFound" : "routes.noOneChangeTrainsFound"
    }
}

/// RN's `search.png`, which is this symbol
private struct SearchGlyph: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        Image(systemName: "magnifyingglass")
            .resizable()
            .scaledToFit()
            // search.png draws its glyph 46pt wide inside its 57.5pt box
            .frame(width: 47, height: 47)
            .frame(width: 57.5, height: 57.5)
            .foregroundStyle(theme.colors.text)
            .opacity(0.7)
            .padding(.bottom, Spacing[2])
            .accessibilityHidden(true)
    }
}

/// `route-list-warning.tsx` on Liquid Glass: the list shows another hour or day than asked for, or routes that aren't from Israel Railways. A glass panel tinted
/// orange floats over the bottom of the list, sliding up from the bottom edge when it first appears.
struct RouteListWarningBar: View {
    let title: String
    let message: String
    var identifier = "route-list-warning"

    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.heebo(14, weight: .bold))
            Text(message).font(.heebo(14))
        }
        .foregroundStyle(theme.colors.text)
        .multilineTextAlignment(.leading)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .padding(.horizontal, 18)
        .padding(.vertical, Spacing[3])
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .glassEffect(
            .regular.tint(Color(red: 1, green: 159 / 255, blue: 10 / 255, opacity: 0.55)),
            in: .rect(cornerRadius: 24, style: .continuous)
        )
        .padding(.horizontal, Spacing[4])
        // A move, never a fade: glass under a faded container doesn't render
        .visualEffect { [isShown] content, proxy in
            content.offset(y: isShown ? 0 : proxy.size.height + proxy.safeAreaInsets.bottom)
        }
        .onAppear {
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { isShown = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(message)")
        .accessibilityIdentifier(identifier)
    }
}

extension RouteListWarning {
    /// The warning's title and message, with RN's dates
    func texts(language: AppLanguage) -> (title: String, message: String) {
        if warningType == .differentHour {
            return (Localized.string("modals.noTrainsFoundForHour"), Localized.string("modals.foundTrainsAtHour"))
        }
        return (
            Localized.string(
                "modals.noTrainsFoundForRequestedDate", LocalizedDate.weekdayDate(requestedTime, language: language)),
            Localized.string("modals.showingTrainsForDate", LocalizedDate.weekdayDate(routesDate, language: language))
        )
    }
}

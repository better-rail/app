import BetterRailKit
import BetterRailUI
import SwiftUI

// The phone's screens around the panels (`app/service-status/_layout.tsx`): the list in a modal with its close button
// (the modal host's), a line pushed inside it, and a station's card on a sheet over it.

/// `service-status-screen.tsx`: how every line is running. Pull to refresh once there is something to refresh.
struct ServiceStatusScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appTheme) private var theme
    @State private var hasData = false

    var body: some View {
        ScrollView {
            ServiceStatusPanel(density: .full) { router.open(.serviceLine(lineId: $0)) }
                .padding(.horizontal, Spacing[4])
                .padding(.top, Spacing[3])
                .padding(.bottom, Spacing[5])
        }
        .refreshable(isEnabled: hasData) { await environment.refetchServiceStatus() }
        .background(theme.colors.background)
        .statusNavigationBar(title: Localized.string("serviceStatus.title"))
        .task {
            for await state in await environment.observeServiceStatus() { hasData = state.data != nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("service-status-screen")
    }
}

/// `line-screen.tsx`: a line's page, pushed inside the service status modal. A station on it opens the station's card.
struct LineScreen: View {
    let lineId: String

    @Environment(Router.self) private var router
    @Environment(\.appTheme) private var theme

    var body: some View {
        ScrollView {
            LinePanel(lineId: lineId, density: .full) { router.open(.serviceStation(stationId: $0)) }
                .padding(Spacing[4])
                .padding(.bottom, Spacing[2])
        }
        .background(theme.colors.background)
        .statusNavigationBar(title: Localized.string("serviceStatus.lineDetails"))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("line-status-screen")
    }
}

/// `station-screen.tsx` on RN's `stationSheetOptions`: a station's card on a sheet that opens at 70% of the screen and
/// grows to all of it, like a place card in Apple Maps. The header's bell and pills take the card to their sections.
struct StationScreen: View {
    let stationId: String

    @Environment(Router.self) private var router
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                StationPanel(stationId: stationId, density: .full) { router.open(.serviceLine(lineId: $0)) }
                    .padding(.bottom, Spacing[5])
                    .environment(\.closeStationPanel) { dismiss() }
                    .environment(\.showStationSection) { section in
                        withAnimation { proxy.scrollTo(section.scrollID, anchor: .top) }
                    }
            }
            .scrollIndicators(.hidden)
        }
        // The photo runs to the sheet's top edge, under its grabber
        .ignoresSafeArea(.container, edges: .top)
        .background(theme.colors.background)
        .presentationDetents([.fraction(0.7), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(theme.colors.background.color)
    }
}

extension View {
    /// The service status stack's bar: the title in the heading font and the text colour, over the page's grey
    fileprivate func statusNavigationBar(title: String) -> some View {
        modifier(StatusNavigationBar(title: title))
    }

    /// `refreshable`, only once there is something to refresh
    @ViewBuilder fileprivate func refreshable(isEnabled: Bool, action: @escaping @Sendable () async -> Void) -> some View {
        if isEnabled { refreshable(action: action) } else { self }
    }
}

private struct StatusNavigationBar: ViewModifier {
    let title: String
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
            // The system blue for the page's own controls; the stack's tint is the bar's
            .tint(Color.blue)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title)
                        .font(theme.headingFont(size: 19, weight: .regular))
                        .foregroundStyle(theme.colors.text)
                        .lineLimit(1)
                }
            }
    }
}

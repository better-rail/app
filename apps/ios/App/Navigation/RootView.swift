import BetterRailKit
import BetterRailUI
import SwiftUI

/// The `(main)` stack under the planner, with the router's modals presented over it.
struct RootView: View {
    @Environment(Router.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    /// Held upright, the unfolded Duo is 669pt wide; on its side, 951pt
    @State private var isUpright = false
    /// The scene as it was last laid out: wide enough for the map beside the app, and taller than wide
    @State private var laidOut = (isWide: false, isUpright: false)

    var body: some View {
        Group {
            if #available(iOS 27, *), router.isSplit {
                MapRoot(isUpright: isUpright) { mainStack.modifier(ModalPresenter(level: 0)) }
            } else {
                mainStack.modifier(ModalPresenter(level: 0))
            }
        }
        .headerTint()
        .background {
            Color.clear
                // Only the unfolded iPhone Duo is this wide, either way up
                .onGeometryChange(for: Bool.self) { $0.size.width >= 600 } action: {
                    laidOut.isWide = $0
                    followLayout()
                }
                .onGeometryChange(for: Bool.self) { $0.size.height > $0.size.width } action: {
                    laidOut.isUpright = $0
                    followLayout()
                }
                // Over the station picker's keyboard, what is left of an upright screen is wider than tall
                .ignoresSafeArea(.keyboard)
        }
        .onChange(of: scenePhase) { followLayout() }
    }

    /// Takes up the shape the scene was laid out in, while the app is on screen. In the background the system lays the
    /// scene out in other shapes for its snapshots, a phone's among them: following that one took the map away and
    /// brought it back, and its sheet came back at the system's width in place of its own.
    private func followLayout() {
        guard UIApplication.shared.applicationState != .background else { return }
        router.setSplit(laidOut.isWide)
        isUpright = laidOut.isUpright
    }

    private var mainStack: some View {
        @Bindable var router = router
        return NavigationStack(path: $router.path) {
            PlannerScreen()
                .toolbar(removing: .sidebarToggle)
                .navigationDestination(for: Route.self) {
                    RouteDestination(route: $0).toolbar(removing: .sidebarToggle)
                        .environment(\.isBesideStatusMap, router.isSplit)
                }
        }
    }
}

/// The unfolded iPhone Duo: the map fills the screen and the app floats over it in a sheet, which presents the
/// router's modals. On its side the sheet is a phone's width on the leading edge, and the map has the room beside it;
/// held upright it spans the screen's width, and the map has the room above it. The sheet is dragged between three
/// heights, its foot staying where it is: the whole of the screen's height, about half of it, and a strip that shows
/// the top of the screen it holds and leaves the map the rest.
@available(iOS 27, *)
private struct MapRoot<Content: View>: View {
    let isUpright: Bool
    @ViewBuilder let content: Content
    @Environment(AppEnvironment.self) private var environment
    @State private var sheetWidth: CGFloat = 0
    @State private var height: CGFloat = 0
    @State private var sideStrip = SideStrip()
    @Environment(\.layoutDirection) private var layoutDirection

    /// On its side, the Duo's status bar strip runs down the right edge whatever the language, so in right-to-left
    /// languages the card stays on the left (trailing) rather than covering it
    private var sheetEdge: HorizontalEdge { layoutDirection == .rightToLeft && !isUpright ? .trailing : .leading }
    @State private var detent = PresentationDetent.large
    /// The height a lowered card goes back to once the station picker closes
    @State private var detentBeforePicker: PresentationDetent?
    /// The screens under a station's card that brought a card drawn over the whole map down, which goes back up over them
    @State private var pathBeforeStation: [Route]?
    @Environment(Router.self) private var router

    /// The top of the screen the card holds: its title, or the stations of a list of trains
    private static var strip: PresentationDetent { .fraction(0.3) }
    private static var half: PresentationDetent { .fraction(0.55) }
    /// Upright, a shorter card at the bottom leaves the map the top of the screen
    private static var uprightHeight: PresentationDetent { .fraction(0.7) }

    /// The height the card covers at the foot of the map, held upright. Drawn up over the whole screen it counts as
    /// its resting height: the map can't be seen then, and with no room left it would frame what it shows in nothing.
    private var coveredHeight: CGFloat {
        guard isUpright else { return 0 }
        return height * (detent == Self.strip ? 0.3 : 0.7)
    }

    var body: some View {
        // A stack for the map's bar, whose items the Duo shows in the strip beside the status bar
        NavigationStack {
            RouteMapPane(
                leadingInset: isUpright ? 0 : sheetWidth, bottomInset: coveredHeight,
                isSheetLowered: detent == Self.strip, sheetEdge: sheetEdge,
                // The card doesn't go back up over the map in use
                willOpenLine: { pathBeforeStation = nil })
        }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .environment(\.sideStrip, sideStrip)
            .sheet(isPresented: .constant(true)) {
                content
                    .environment(\.sideStrip, sideStrip)
                    // A presented controller takes its layout direction from UIKit, not the presenter's environment
                    .appLanguage(environment.language)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { sheetWidth = $0 }
                    .presentationPlacement(sheetEdge == .leading ? .leading : .trailing)
                    .presentationSizing(CardSizing(isUpright: isUpright))
                    .presentationDetents(
                        isUpright ? [Self.strip, Self.uprightHeight, .large] : [Self.strip, Self.half, .large],
                        selection: $detent)
                    .presentationDragIndicator(.hidden)
                    // Up through the largest detent there is: naming one the sheet doesn't have turns the map's touches off
                    .presentationBackgroundInteraction(.enabled(upThrough: .large))
                    .interactiveDismissDisabled()
            }
            // Turned, the card opens at that way's own height
            .onChange(of: isUpright, initial: true) {
                detent = restingDetent
                detentBeforePicker = nil
                pathBeforeStation = nil
            }
            // Upright, a card over the whole screen hides the station the map goes to
            .onChange(of: router.statusStationId == nil) { _, isClosed in
                if !isClosed, isUpright, detent == .large {
                    pathBeforeStation = router.path
                    detent = Self.uprightHeight
                } else if isClosed, let before = pathBeforeStation {
                    pathBeforeStation = nil
                    if router.path == before { detent = .large }
                }
            }
            // A lowered card has no room for the station picker over the keyboard, or for a station's card
            .onChange(of: router.modals.contains(where: \.isInPlace)) { _, isPicking in
                if isPicking, detent == Self.strip || detent == Self.half {
                    detentBeforePicker = detent
                    detent = restingDetent
                } else if !isPicking, let before = detentBeforePicker {
                    detentBeforePicker = nil
                    detent = before
                }
            }
    }

    private var restingDetent: PresentationDetent { isUpright ? Self.uprightHeight : .large }
}

/// On its side, about a phone's width, so the planner and the route list keep their iPhone layout beside the map.
/// Upright, the screen's width: a phone-wide card there left the map a sliver beside it. The full height either way.
/// The system caps both at the screen's.
@available(iOS 27, *)
private struct CardSizing: PresentationSizing {
    let isUpright: Bool

    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        ProposedViewSize(width: isUpright ? .infinity : 400, height: .infinity)
    }
}

extension EnvironmentValues {
    /// Shown in the split layout's detail column, beside the route list
    @Entry var isSplitDetail = false
}

/// Presents the router's modal at `level` as a sheet, a full-screen cover or in place, over the content; the modal
/// presents the next level.
private struct ModalPresenter: ViewModifier {
    let level: Int
    @Environment(Router.self) private var router
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let current = router.modal(at: level)
        let inPlace = current?.isInPlace == true ? current : nil
        let modal = inPlace == nil ? current : nil
        let isCover = modal?.root.presentation == .fullScreenCover || modal?.coversScreen == true
        // The presenter's resolved scheme: a modal handed nil keeps the dark or light it was last given
        ZStack {
            content
                .accessibilityHidden(inPlace != nil)
                // The keyboard is the modal's: what's under it stays where it was
                .ignoresSafeArea(.keyboard, edges: inPlace == nil ? [] : .bottom)
            if let inPlace {
                ModalHost(level: level, modal: inPlace)
                    .environment(\.isInCard, true)
                    // Behind the glass keyboard too, where the screen underneath would show through
                    .background { theme.colors.secondaryBackground.color.ignoresSafeArea() }
                    .id(inPlace.id)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                    .zIndex(1)
            }
        }
            .animation(.smooth(duration: 0.4), value: inPlace?.id)
            .sheet(item: binding(isCover ? nil : modal)) {
                ModalHost(level: level, modal: $0).preferredColorScheme(colorScheme)
                    // Presented over a modal in the card, it is not in there itself
                    .environment(\.isInCard, false)
            }
            .fullScreenCover(item: binding(isCover ? modal : nil)) {
                ModalHost(level: level, modal: $0).preferredColorScheme(colorScheme)
                    .environment(\.isInCard, false)
            }
    }

    /// Dismissing removes only the modal that was shown, so a modal replaced meanwhile stays
    private func binding(_ modal: PresentedModal?) -> Binding<PresentedModal?> {
        Binding(
            get: { modal },
            set: { if $0 == nil, let modal { router.dismiss(modal.id) } })
    }
}

private struct ModalHost: View {
    let level: Int
    let modal: PresentedModal
    @Environment(Router.self) private var router
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appTheme) private var theme

    var body: some View {
        // A presented controller takes its layout direction from UIKit, not the presenter's environment
        if modal.root == .serviceStatus, modal.coversScreen {
            // What opens over the list is presented by the sheet that holds it
            ServiceStatusOverMap(
                path: modal.path, stationId: router.statusStationId, openLine: { router.showLine($0, in: modal.id) }
            ) {
                stack.modifier(ModalPresenter(level: level + 1))
            }
            .appLanguage(environment.language)
        } else {
            content
                .appLanguage(environment.language)
                .modifier(ModalPresenter(level: level + 1))
        }
    }

    @ViewBuilder private var content: some View {
        if modal.root.presentation == .formSheet {
            RouteDestination(route: modal.root).formSheet()
        } else if modal.root.presentation == .stationSheet {
            // The card sets its own detents and toolbar, over its photo
            RouteDestination(route: modal.root)
        } else if modal.root == .settings(nil) {
            SettingsModalLayout(modalID: modal.id, close: { router.dismiss(modal.id) }) { stack }
        } else {
            stack
        }
    }

    private var stack: some View {
        NavigationStack(
            path: Binding(
                get: { router.modalPath(modal.id) }, set: { router.setModalPath(modal.id, $0) })
        ) {
            RouteDestination(route: modal.root)
                .tint(barTint)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { router.dismiss(modal.id) } label: {
                            Image(systemName: "xmark").foregroundStyle(Color.primary)
                        }
                        .accessibilityLabel(Localized.string("common.close"))
                    }
                }
                .navigationDestination(for: Route.self) { RouteDestination(route: $0).tint(barTint) }
        }
        .tint(barTint)
    }

    /// In RN's legacy-header stacks (settings, voucher) the glass bar buttons and alerts keep the label color, not
    /// headerTintColor; their content takes the system blue from `legacyOpaqueNavigationBar`
    private var barTint: Color {
        switch modal.root {
        case .settings, .voucher: Color.primary
        default: theme.colors.accentText.color
        }
    }
}

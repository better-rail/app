import BetterRailKit
import BetterRailUI
import SwiftUI

/// The `(main)` stack under the planner, with the router's modals presented over it.
struct RootView: View {
    @Environment(Router.self) private var router

    var body: some View {
        Group {
            if router.isSplit {
                NavigationSplitView(columnVisibility: .constant(.all)) {
                    mainStack
                        .navigationSplitViewColumnWidth(min: 360, ideal: 420, max: 460)
                } detail: {
                    NavigationStack { RouteDetailColumn() }
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                mainStack
            }
        }
        .headerTint()
        .modifier(ModalPresenter(level: 0))
        // RN's `useSplitLayout`: only the unfolded iPhone Duo is this wide
        .onGeometryChange(for: Bool.self) { $0.size.width >= 768 } action: { router.setSplit($0) }
    }

    private var mainStack: some View {
        @Bindable var router = router
        return NavigationStack(path: $router.path) {
            PlannerScreen()
                .toolbar(removing: .sidebarToggle)
                .navigationDestination(for: Route.self) {
                    RoutePlaceholder(route: $0).toolbar(removing: .sidebarToggle)
                }
        }
    }
}

/// The split layout's detail column: the route picked in the list, or a hint to pick one
private struct RouteDetailColumn: View {
    @Environment(Router.self) private var router
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appTheme) private var theme

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let params = router.detail != nil ? environment.navigationParams.routeDetails : nil
        ZStack {
            if let params {
                RouteDetailsScreen(kind: .routeDetails)
                    .environment(\.isSplitDetail, true)
                    .id(params)
                    .transition(.opacity)
            } else {
                hint
            }
        }
        // A short crossfade as another route is picked; the minute refresh doesn't change the params
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: params)
    }

    private var hint: some View {
        ContentUnavailableView {
            Image(systemName: "tram.fill")
                .font(.system(size: 44))
                .foregroundStyle(.tertiary)
        } description: {
            Text(NativeStrings.string(router.path.isEmpty ? "split.planTrip" : "split.selectRoute"))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.colors.background)
    }
}

extension EnvironmentValues {
    /// Shown in the split layout's detail column, beside the route list
    @Entry var isSplitDetail = false
}

/// Presents the router's modal at `level` as a sheet or a full-screen cover; the modal presents the next level.
private struct ModalPresenter: ViewModifier {
    let level: Int
    @Environment(Router.self) private var router
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let modal = router.modal(at: level)
        let isCover = modal?.root.presentation == .fullScreenCover || modal?.coversScreen == true
        // The presenter's resolved scheme: a modal handed nil keeps the dark or light it was last given
        content
            .sheet(item: binding(isCover ? nil : modal)) {
                ModalHost(level: level, modal: $0).preferredColorScheme(colorScheme)
            }
            .fullScreenCover(item: binding(isCover ? modal : nil)) {
                ModalHost(level: level, modal: $0).preferredColorScheme(colorScheme)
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
        content
            .appLanguage(environment.language)
            .modifier(ModalPresenter(level: level + 1))
    }

    @ViewBuilder private var content: some View {
        if modal.root.presentation == .formSheet {
            RoutePlaceholder(route: modal.root).formSheet()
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
            RoutePlaceholder(route: modal.root)
                .tint(barTint)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { router.dismiss(modal.id) } label: {
                            Image(systemName: "xmark").foregroundStyle(Color.primary)
                        }
                        .accessibilityLabel(Localized.string("common.close"))
                    }
                }
                .navigationDestination(for: Route.self) { RoutePlaceholder(route: $0).tint(barTint) }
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

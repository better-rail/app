import BetterRailKit
import BetterRailUI
import SwiftUI

/// The `(main)` stack under the planner, with the router's modals presented over it.
struct RootView: View {
    @Environment(Router.self) private var router

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.path) {
            PlannerScreen()
                .navigationDestination(for: Route.self) {
                    RoutePlaceholder(route: $0).stationMorphDestination(for: $0)
                }
        }
        .stationMorphScope()
        .headerTint()
        .modifier(ModalPresenter(level: 0))
    }
}

/// Presents the router's modal at `level` as a sheet or a full-screen cover; the modal presents the next level.
private struct ModalPresenter: ViewModifier {
    let level: Int
    @Environment(Router.self) private var router
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let modal = router.modal(at: level)
        let isCover = modal?.root.presentation == .fullScreenCover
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
        } else {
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

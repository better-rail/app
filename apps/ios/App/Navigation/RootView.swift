import BetterRailKit
import BetterRailUI
import SwiftUI

/// The `(main)` stack under the planner, with the router's modals presented over it.
struct RootView: View {
    @Environment(Router.self) private var router

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.path) {
            PlannerPlaceholder()
                .navigationDestination(for: Route.self) { RoutePlaceholder(route: $0) }
        }
        .modifier(ModalPresenter(level: 0))
    }
}

/// Presents the router's modal at `level` as a sheet or a full-screen cover; the modal presents the next level.
private struct ModalPresenter: ViewModifier {
    let level: Int
    @Environment(Router.self) private var router

    func body(content: Content) -> some View {
        let modal = router.modal(at: level)
        let isCover = modal?.root.presentation == .fullScreenCover
        content
            .sheet(item: binding(isCover ? nil : modal)) { ModalHost(level: level, modal: $0) }
            .fullScreenCover(item: binding(isCover ? modal : nil)) { ModalHost(level: level, modal: $0) }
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

    var body: some View {
        content.modifier(ModalPresenter(level: level + 1))
    }

    @ViewBuilder private var content: some View {
        if modal.root.presentation == .formSheet {
            FitToContentsSheet { RoutePlaceholder(route: modal.root) }
        } else {
            NavigationStack(
                path: Binding(
                    get: { router.modalPath(modal.id) }, set: { router.setModalPath(modal.id, $0) })
            ) {
                RoutePlaceholder(route: modal.root)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(Localized.string("common.close"), systemImage: "xmark") { router.dismiss(modal.id) }
                        }
                    }
                    .navigationDestination(for: Route.self) { RoutePlaceholder(route: $0) }
            }
        }
    }
}

/// RN's `formSheetOptions`: `sheetAllowedDetents: "fitToContents"` with a grabber.
private struct FitToContentsSheet<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 200

    var body: some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .presentationDetents([.height(height)])
            .presentationDragIndicator(.visible)
    }
}

import BetterRailKit
import Foundation
import Observation

/// A presented modal: its first screen and what was pushed inside it (a nested `_layout.tsx` stack).
struct PresentedModal: Identifiable, Hashable {
    let id = UUID()
    var root: Route
    var path: [Route] = []
}

/// The navigation state: the `(main)` stack under the planner, and the modals over it, each presented by the one
/// below (RN's root stack).
@MainActor
@Observable
final class Router {
    var path: [Route] = []
    private(set) var modals: [PresentedModal] = []

    /// The screen on top
    var top: Route? {
        if let modal = modals.last { return modal.path.last ?? modal.root }
        return path.last
    }

    /// Opens a screen the way expo-router navigates to it: a main-stack screen closes the modals, a screen of the
    /// open modal's flow pushes inside it, and any other modal presents over the top one.
    func open(_ route: Route) {
        if route.presentation == .push {
            modals = []
            path.append(route)
        } else if let flow = route.flow, let last = modals.indices.last, modals[last].root.flow == flow {
            modals[last].path.append(route)
        } else {
            modals.append(PresentedModal(root: route))
        }
    }

    func goHome() {
        modals = []
        path = []
    }

    /// Closes the modals and the screens earlier links opened, then pushes the list (`dismissDeepLinkedScreens`)
    func openDeepLinkedList(_ params: RouteListParams) {
        modals = []
        if let first = path.firstIndex(where: \.isDeepLinked) { path.removeSubrange(first...) }
        path.append(.routeList(params))
    }

    /// `router.navigate("/active-ride")`: back to the open one, else presented on top
    func openActiveRide() {
        if let index = modals.firstIndex(where: { $0.root == .activeRide }) {
            modals.removeSubrange((index + 1)...)
            modals[index].path = []
        } else {
            modals.append(PresentedModal(root: .activeRide))
        }
    }

    func modal(at level: Int) -> PresentedModal? {
        modals.indices.contains(level) ? modals[level] : nil
    }

    /// Dismisses the modal and every one above it
    func dismiss(_ id: PresentedModal.ID) {
        guard let index = modals.firstIndex(where: { $0.id == id }) else { return }
        modals.removeSubrange(index...)
    }

    func modalPath(_ id: PresentedModal.ID) -> [Route] {
        modals.first { $0.id == id }?.path ?? []
    }

    func setModalPath(_ id: PresentedModal.ID, _ newPath: [Route]) {
        guard let index = modals.firstIndex(where: { $0.id == id }) else { return }
        modals[index].path = newPath
    }
}

extension Route {
    fileprivate var isDeepLinked: Bool {
        if case .routeList(let params) = self { params.deepLink } else { false }
    }
}

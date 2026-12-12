import BetterRailKit
import Foundation
import Observation

/// A presented modal: its first screen and what was pushed inside it (a nested `_layout.tsx` stack).
struct PresentedModal: Identifiable, Hashable {
    let id = UUID()
    var root: Route
    var path: [Route] = []
    /// Shown full screen though its route is a sheet: settings opened on the unfolded Duo, whose sheets stay
    /// phone-narrow. Kept after folding, so the modal isn't presented again.
    var coversScreen = false
}

/// The navigation state: the `(main)` stack under the planner, and the modals over it, each presented by the one
/// below (RN's root stack).
@MainActor
@Observable
final class Router {
    var path: [Route] = [] {
        // Back to the planner closes the details beside the list
        didSet { if !path.contains(where: \.isRouteList) { detail = nil } }
    }
    private(set) var modals: [PresentedModal] = []
    /// The split layout (unfolded iPhone Duo): route details shows in the detail column instead of the stack
    private(set) var isSplit = false
    private(set) var detail: Route?

    /// The screen on top; in the split layout, the details beside the list
    var top: Route? {
        if let modal = modals.last { return modal.path.last ?? modal.root }
        return detail ?? path.last
    }

    /// Opens a screen the way expo-router navigates to it: a main-stack screen closes the modals, a screen of the
    /// open modal's flow pushes inside it, and any other modal presents over the top one.
    func open(_ route: Route) {
        if route.presentation == .push {
            modals = []
            if isSplit, route == .routeDetails {
                detail = route
            } else {
                if route.isRouteList { detail = nil }
                path.append(route)
            }
        } else if let flow = route.flow, let last = modals.indices.last, modals[last].root.flow == flow {
            modals[last].path.append(route)
        } else {
            modals.append(PresentedModal(root: route, coversScreen: isSplit && route == .settings(nil)))
        }
    }

    func goHome() {
        modals = []
        path = []
    }

    /// Moves route details between the stack and the detail column as the window crosses the split width
    func setSplit(_ split: Bool) {
        guard split != isSplit else { return }
        isSplit = split
        if split, path.last == .routeDetails {
            path.removeLast()
            detail = .routeDetails
        } else if !split, let detail {
            self.detail = nil
            path.append(detail)
        }
    }

    /// Closes the modals and the screens earlier links opened, then pushes the list (`dismissDeepLinkedScreens`)
    func openDeepLinkedList(_ params: RouteListParams) {
        modals = []
        if let first = path.firstIndex(where: \.isDeepLinked) { path.removeSubrange(first...) }
        detail = nil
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
    fileprivate var isRouteList: Bool {
        if case .routeList = self { true } else { false }
    }

    fileprivate var isDeepLinked: Bool {
        if case .routeList(let params) = self { params.deepLink } else { false }
    }
}

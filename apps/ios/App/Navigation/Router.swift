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
    /// Drawn over the screen that opened it, in the same sheet: the station picker in the map layout, where a cover
    /// would take the whole screen, map and all. Kept after folding, like `coversScreen`.
    var isInPlace = false
}

/// The navigation state: the `(main)` stack under the planner, and the modals over it, each presented by the one
/// below (RN's root stack).
@MainActor
@Observable
final class Router {
    var path: [Route] = []
    private(set) var modals: [PresentedModal] = []
    /// The map layout (unfolded iPhone Duo): the stack floats in a sheet over the map
    private(set) var isSplit = false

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
        } else if let last = modals.indices.last, route.pushesIn(modals[last].root.flow) {
            modals[last].path.append(route)
        } else if let list = route.initialRoute {
            open(route, over: list)
        } else {
            modals.append(
                PresentedModal(
                    root: route, coversScreen: isSplit && route == .settings(nil), isInPlace: opensInPlace(route)))
        }
    }

    /// A sheet sized to its content has no room for the picker, which still covers the screen there
    private func opensInPlace(_ route: Route) -> Bool {
        guard isSplit, case .selectStation = route else { return false }
        return modals.last.map { $0.root.presentation == .sheet } ?? true
    }

    /// A screen that keeps another beneath it however it was reached (`unstable_settings.initialRouteName`): a line's
    /// page, pushed in the service status modal's stack, or a station's card, presented over that modal. A link
    /// straight to either opens the list of lines first. Navigates rather than pushes (`router.navigate`): a card or
    /// a page already on top is reused, not stacked.
    private func open(_ route: Route, over list: Route) {
        guard top != route else { return }
        let listIndex = modals.lastIndex { $0.root == list }
        if route.flow == list.flow {
            // A page of the list's own stack: what covers the stack (a station's card) closes
            if let listIndex {
                modals.removeSubrange((listIndex + 1)...)
                if modals[listIndex].path.last != route { modals[listIndex].path.append(route) }
            } else {
                modals.append(PresentedModal(root: list, path: [route]))
            }
        } else {
            if listIndex == nil { modals.append(PresentedModal(root: list)) }
            // One card at a time: another station replaces the one showing
            if let last = modals.last, last.root.presentation == route.presentation { modals.removeLast() }
            modals.append(PresentedModal(root: route))
        }
    }

    func goHome() {
        modals = []
        path = []
    }

    func setSplit(_ split: Bool) {
        isSplit = split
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

    /// Closes the modal showing `route`. A modal in place has no presentation of its own for `\.dismiss` to end.
    func close(_ route: Route) {
        if let modal = modals.last(where: { $0.root == route }) { dismiss(modal.id) }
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

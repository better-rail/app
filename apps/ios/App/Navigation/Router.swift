import BetterRailKit
import Foundation
import Observation
import SwiftUI

/// A presented modal: its first screen and what was pushed inside it (a nested `_layout.tsx` stack).
struct PresentedModal: Identifiable, Hashable {
    let id = UUID()
    var root: Route
    var path: [Route] = []
    /// Shown full screen though its route is a sheet: settings opened on the unfolded Duo, whose sheets stay
    /// phone-narrow, and the service status with its own map (on the unfolded Duo it is in the card instead). Kept after folding, so the modal isn't presented again.
    var coversScreen = false
    /// Drawn over the screen that opened it, in the same sheet: the station picker in the map layout, where a cover
    /// would take the whole screen, map and all, and a station's card there, whose sheet would lie over the station on
    /// the map. The picker is kept after folding, like `coversScreen`; the station's card is a sheet again.
    var isInPlace = false

    init(root: Route, path: [Route] = [], isSplit: Bool, isInPlace: Bool = false) {
        self.root = root
        self.path = path
        coversScreen = isSplit ? root == .settings(nil) : root.isStatusRoot
        self.isInPlace = isInPlace
    }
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
    /// In the map layout, the train open up close, over the stack it was opened in, its bar included: a cover would take
    /// the whole screen, map and all. `level` is the stack's, 0 for the main one.
    private(set) var openTrain: (viewer: TrainViewerState, level: Int)?
    /// The service status is on its announced changes rather than its lines. It goes along as the Duo is folded and
    /// unfolded.
    var isOnUpdates = false
    /// The one that shows on the page of a route's stations, once it was switched. It goes along too.
    private var switchedStationId: String?
    @ObservationIgnored private var moving: Task<Void, Never>?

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
            path.removeAll { $0.flow == .serviceStatus }
            path.append(route)
        } else if let last = modals.indices.last, route.pushesIn(modals[last].root.flow) {
            modals[last].path.append(route)
        } else if isSplit, route.flow == .serviceStatus {
            openInCard(route)
        } else if let list = route.initialRoute {
            open(route, over: list)
        } else {
            present(PresentedModal(root: route, isSplit: isSplit, isInPlace: opensInPlace(route)))
        }
    }

    /// A sheet sized to its content has no room for the picker, which still covers the screen there
    private func opensInPlace(_ route: Route) -> Bool {
        guard isSplit, case .selectStation = route else { return false }
        return modals.last.map { $0.root.presentation == .sheet } ?? true
    }

    /// The service status takes the card's place beside the map, on top of what the card has, rather than a modal over
    /// both: the map shows its lines. Always the list first, then the page it leads to.
    private func openInCard(_ route: Route) {
        modals = []
        if route.isStatusRoot {
            if let open = path.firstIndex(of: route) { return path.removeSubrange((open + 1)...) }
            startAnew(route)
        } else if !isStatusInCard {
            startAnew(.serviceStatus)
            path.append(.serviceStatus)
        }
        if path.last != route { path.append(route) }
    }

    /// The service status opens on its lines, and a route's stations on the origin
    private func startAnew(_ root: Route) {
        if root == .serviceStatus { isOnUpdates = false } else { switchedStationId = nil }
    }

    /// The service status, or a page on its map, is open in the card beside the map
    var isStatusInCard: Bool { path.contains(where: \.isStatusRoot) }

    /// A line tapped on the map beside the card, in place of the line or train that is open there
    func showLineInCard(_ lineId: String) {
        guard isStatusInCard else { return open(.serviceLine(lineId: lineId)) }
        modals = []
        Self.showLine(lineId, in: &path)
    }

    private static func showLine(_ lineId: String, in path: inout [Route]) {
        let root = path.lastIndex(where: \.isStatusRoot) ?? -1
        path.replaceSubrange((root + 1)..., with: [.serviceLine(lineId: lineId)])
    }

    /// The station whose card is open over the service status, which its map goes to
    var statusStationId: String? {
        modals.lazy.compactMap { if case .serviceStation(let stationId) = $0.root { stationId } else { nil } }.first
    }

    /// The station that `page` is on, when it is that of a route's stations: the map goes to it
    func routeStationId(on page: Route?) -> String? {
        guard case .routeStations(let originId, _) = page else { return nil }
        return switchedStationId ?? originId
    }

    func showRouteStation(_ stationId: String) { switchedStationId = stationId }

    /// A line tapped on the map behind the service status sheet, in place of the page that is open there and of a
    /// station's card over it
    func showLine(_ lineId: String, in id: PresentedModal.ID) {
        guard let index = modals.firstIndex(where: { $0.id == id }) else { return }
        modals.removeSubrange((index + 1)...)
        Self.showLine(lineId, in: &modals[index].path)
    }

    /// A screen that keeps another beneath it however it was reached (`unstable_settings.initialRouteName`): a line's
    /// page, pushed in the service status modal's stack, or a station's card, presented over that modal. A link
    /// straight to either opens the list of lines first. Navigates rather than pushes (`router.navigate`): a card or
    /// a page already on top is reused, not stacked.
    private func open(_ route: Route, over list: Route) {
        guard top != route else { return }
        let listIndex = modals.lastIndex { $0.root == list || list == .serviceStatus && $0.root.isStatusRoot }
        if route.flow == list.flow {
            // A page of the list's own stack: what covers the stack (a station's card) closes
            if let listIndex {
                modals.removeSubrange((listIndex + 1)...)
                if modals[listIndex].path.last != route { modals[listIndex].path.append(route) }
            } else {
                present(PresentedModal(root: list, path: [route], isSplit: isSplit))
            }
        } else {
            if isSplit, list == .serviceStatus {
                if !isStatusInCard {
                    startAnew(list)
                    path.append(list)
                }
            } else if listIndex == nil {
                present(PresentedModal(root: list, isSplit: isSplit))
            }
            // One card at a time: another station replaces the one showing
            if let last = modals.last, last.root.presentation == route.presentation { modals.removeLast() }
            modals.append(PresentedModal(root: route, isSplit: isSplit, isInPlace: isSplit && list == .serviceStatus))
        }
    }

    /// The service status over its map goes up in place, unanimated: the system holds its sheet back until the screen
    /// under it has arrived, so that screen is there at once and the map fades in as the sheet rises
    private func present(_ modal: PresentedModal) {
        if modal.root.isStatusRoot { startAnew(modal.root) }
        if modal.root.isStatusRoot, modal.coversScreen {
            unanimated { modals.append(modal) }
        } else {
            modals.append(modal)
        }
    }

    func openInCard(_ viewer: TrainViewerState) { openTrain = (viewer, modals.count) }

    func closeInCard(_ viewer: TrainViewerState) {
        if openTrain?.viewer === viewer { openTrain = nil }
    }

    func goHome() {
        modals = []
        path = []
    }

    /// The service status goes along as the Duo is folded and unfolded: a modal with its own map on one side, in the
    /// card beside the map on the other. The two layouts are different views that are both there for a moment as they
    /// change places, and a modal that comes or goes meanwhile is presented by both, or left behind: it goes before
    /// they do, and comes after.
    func setSplit(_ split: Bool) {
        moving?.cancel()
        moving = nil
        if split, !isSplit, let index = modals.firstIndex(where: \.root.isStatusRoot) {
            unanimated {
                let status = modals.remove(at: index)
                path += [status.root] + status.path
                setStationInPlace(true)
            }
            moving = Task {
                try? await Task.sleep(for: .milliseconds(100))
                if !Task.isCancelled { isSplit = true }
            }
            return
        }
        isSplit = split
        guard !split, isStatusInCard else { return }
        moving = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let index = path.firstIndex(where: \.isStatusRoot) else { return }
            unanimated {
                modals.insert(PresentedModal(root: path[index], path: Array(path[(index + 1)...]), isSplit: false), at: 0)
                path.removeSubrange(index...)
                setStationInPlace(false)
            }
        }
    }

    /// A station's card goes along with the service status it is over: in the card beside the map, or a sheet
    private func setStationInPlace(_ isInPlace: Bool) {
        for index in modals.indices {
            if case .serviceStation = modals[index].root { modals[index].isInPlace = isInPlace }
        }
    }

    private func unanimated(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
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
            modals.append(PresentedModal(root: .activeRide, isSplit: isSplit))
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

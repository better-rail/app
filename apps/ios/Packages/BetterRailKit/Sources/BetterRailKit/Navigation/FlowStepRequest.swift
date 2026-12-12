import Foundation

/// An open modal's stack: its first screen and what was pushed inside it
public struct ModalStack: Hashable, Sendable {
    public var id: UUID
    public var root: Route
    public var path: [Route]

    public init(id: UUID, root: Route, path: [Route]) {
        self.id = id
        self.root = root
        self.path = path
    }

    public var top: Route { path.last ?? root }
}

/// A request a modal flow's step sent (an SMS, a code check, an order). Its reply moves the flow on only while that
/// step is still on top of the same modal, so a reply to a dismissed flow can't push into another booking or reopen
/// the one the rider closed.
public struct FlowStepRequest: Hashable, Sendable {
    public let modalId: UUID
    public let step: Route

    /// Bound to the step on top of the flow's last open modal; nil when the flow isn't open
    public init?(flow: ModalFlow, modals: [ModalStack]) {
        guard let modal = modals.last(where: { $0.root.flow == flow }) else { return nil }
        modalId = modal.id
        step = modal.top
    }

    /// The modal's path with `next` pushed after the step, or in its place; nil when the request is stale
    public func path(opening next: Route, replacingStep: Bool, in modals: [ModalStack]) -> [Route]? {
        guard let modal = modals.first(where: { $0.id == modalId }), modal.top == step else { return nil }
        return (replacingStep ? Array(modal.path.dropLast()) : modal.path) + [next]
    }
}

import Foundation

// The slice of ActivityKit `LiveActivitiesController` uses, so its logic runs (and is tested) without ActivityKit.
// `ActivityKitSystem` is the real one.

/// `ActivityState`, without ActivityKit
public enum LiveActivityState: Sendable, Hashable {
    case active, ended, dismissed, stale, other
}

public protocol LiveActivityHandle: Sendable {
    var id: String { get }
    var attributes: BetterRailActivityAttributes { get }
    var state: LiveActivityState { get }
    /// The content the activity last showed, readable after it ended too
    var contentState: BetterRailActivityAttributes.ContentState { get }
    var pushToken: Data? { get }
    /// Subscribes when read, like `Activity.pushTokenUpdates`
    var pushTokenUpdates: AsyncStream<Data> { get }
    var stateUpdates: AsyncStream<LiveActivityState> { get }
    /// Ends the activity and removes it right away
    func end() async
    /// Re-applies the current content and stale date, so the widget redraws
    func redraw() async
}

public protocol LiveActivitySystem: Sendable {
    var areActivitiesEnabled: Bool { get }
    var frequentPushesEnabled: Bool { get }
    var activities: [any LiveActivityHandle] { get }
    /// Subscribes when read, like `Activity.activityUpdates`
    var activityUpdates: AsyncStream<any LiveActivityHandle> { get }
    /// Subscribes when read. Subscribing makes ActivityKit flush every pending token, the activities' update tokens too.
    var pushToStartTokenUpdates: AsyncStream<Data> { get }
    /// Requests an activity that gets push updates (`pushType: .token`)
    func request(
        attributes: BetterRailActivityAttributes, state: BetterRailActivityAttributes.ContentState, staleDate: Date
    ) throws -> any LiveActivityHandle
}

extension Data {
    /// A push token as APNs and the server spell it
    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}

#if os(iOS) && canImport(ActivityKit)
import ActivityKit

public struct ActivityKitSystem: LiveActivitySystem {
    public init() {}

    public var areActivitiesEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }
    public var frequentPushesEnabled: Bool { ActivityAuthorizationInfo().frequentPushesEnabled }

    public var activities: [any LiveActivityHandle] {
        Activity<BetterRailActivityAttributes>.activities.map(ActivityKitActivity.init)
    }

    public var activityUpdates: AsyncStream<any LiveActivityHandle> {
        relay(Activity<BetterRailActivityAttributes>.activityUpdates) { ActivityKitActivity($0) }
    }

    public var pushToStartTokenUpdates: AsyncStream<Data> {
        relay(Activity<BetterRailActivityAttributes>.pushToStartTokenUpdates) { $0 }
    }

    public func request(
        attributes: BetterRailActivityAttributes, state: BetterRailActivityAttributes.ContentState, staleDate: Date
    ) throws -> any LiveActivityHandle {
        let content = ActivityContent(state: state, staleDate: staleDate)
        return ActivityKitActivity(try Activity.request(attributes: attributes, content: content, pushType: .token))
    }
}

/// ActivityKit's `Activity` isn't marked Sendable, though the RN bridge has always used it across tasks.
struct ActivityKitActivity: LiveActivityHandle, @unchecked Sendable {
    let activity: Activity<BetterRailActivityAttributes>

    init(_ activity: Activity<BetterRailActivityAttributes>) {
        self.activity = activity
    }

    var id: String { activity.id }
    var attributes: BetterRailActivityAttributes { activity.attributes }
    var pushToken: Data? { activity.pushToken }

    var state: LiveActivityState { LiveActivityState(activity.activityState) }
    var contentState: BetterRailActivityAttributes.ContentState { activity.content.state }

    var pushTokenUpdates: AsyncStream<Data> { relay(activity.pushTokenUpdates) { $0 } }

    var stateUpdates: AsyncStream<LiveActivityState> {
        relay(activity.activityStateUpdates) { LiveActivityState($0) }
    }

    func end() async {
        await activity.end(nil, dismissalPolicy: .immediate)
    }

    func redraw() async {
        await activity.update(ActivityContent(state: activity.content.state, staleDate: activity.content.staleDate))
    }
}

extension LiveActivityState {
    init(_ state: ActivityState) {
        switch state {
        case .active: self = .active
        case .ended: self = .ended
        case .dismissed: self = .dismissed
        case .stale: self = .stale
        default: self = .other
        }
    }
}

/// Re-yields an ActivityKit sequence; subscribes right away, as reading the ActivityKit property would.
private func relay<Base: AsyncSequence, Element: Sendable>(
    _ base: Base, _ transform: @escaping @Sendable (Base.Element) -> Element
) -> AsyncStream<Element> where Base: SendableMetatype, Base.AsyncIterator: SendableMetatype, Base.Failure == Never {
    let box = UncheckedBox(base)
    return AsyncStream { continuation in
        let task = Task {
            var iterator = box.value.makeAsyncIterator()
            while let element = await iterator.next(isolation: nil) {
                continuation.yield(transform(element))
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
    }
}

private struct UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}
#endif

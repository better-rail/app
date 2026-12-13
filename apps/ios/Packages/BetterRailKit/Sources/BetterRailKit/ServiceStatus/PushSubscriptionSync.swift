import Foundation
import Observation

/// Whether pushes can be shown (`AlertsPermission`).
public enum PushPermission: String, Sendable, Hashable {
    case granted, denied, undetermined
}

/// A subscription sync's outcome, for the settings screen (`PushSyncStatus`):
/// - ok: the server holds what the rider asked for (or nothing was asked for)
/// - noPermission: not sent, as nothing could be shown
/// - offline: the server couldn't be reached; it's retried
/// - failed: the device couldn't be registered (no push token, the server refused); it's retried
public enum PushSyncStatus: String, Sendable, Hashable {
    case ok, noPermission, offline, failed
}

/// Keeps a server-side push subscription in step with a list the rider keeps in settings: the station alerts and
/// the Delay Notifications trains (`push-subscription-sync.ts`).
///
/// The server needs the device's push token, language and the whole list, and a PUT replaces the subscription. So
/// whenever the list changes, the app launches, the token changes or the notification permission changes, the whole
/// list goes again. An emptied list is a DELETE, and so is a permission taken away: the server stops pushing to a
/// device that can't show them. The token the server holds the subscription under is kept, so the DELETE names it
/// even after the token changed. A sync that fails is retried with a backoff while the app is active, when the
/// network comes back, and when the app next comes to the foreground.
@MainActor
@Observable
public final class PushSubscriptionSync {
    /// What a subscription is made of; the closures read the settings each time, so a sync sends what's there now.
    public struct Spec {
        /// Names the subscription in error reports
        public var name: String
        public var hasItems: @MainActor () -> Bool
        /// The token the server holds the subscription under (nil: none, "": unknown)
        public var registeredToken: @MainActor () -> String?
        public var setRegisteredToken: @MainActor (String?) -> Void
        public var subscribe: @MainActor (PushDevice) async throws -> Void
        public var unsubscribe: @MainActor (String) async throws -> Void

        public init(
            name: String, hasItems: @escaping @MainActor () -> Bool,
            registeredToken: @escaping @MainActor () -> String?,
            setRegisteredToken: @escaping @MainActor (String?) -> Void,
            subscribe: @escaping @MainActor (PushDevice) async throws -> Void,
            unsubscribe: @escaping @MainActor (String) async throws -> Void
        ) {
            self.name = name
            self.hasItems = hasItems
            self.registeredToken = registeredToken
            self.setRegisteredToken = setRegisteredToken
            self.subscribe = subscribe
            self.unsubscribe = unsubscribe
        }
    }

    /// The device side, shared by every subscription
    public struct Device {
        public var permission: @MainActor () async -> PushPermission
        /// The APNs token, as hex; throws when there's none to be had
        public var token: @MainActor () async throws -> String
        public var locale: @MainActor () -> AppLanguage
        /// Unexpected failures (a refused request, no token), by step
        public var report: @MainActor (_ error: any Error, _ name: String, _ step: String) -> Void
        public var sleep: @Sendable (TimeInterval) async throws -> Void

        public init(
            permission: @escaping @MainActor () async -> PushPermission,
            token: @escaping @MainActor () async throws -> String, locale: @escaping @MainActor () -> AppLanguage,
            report: @escaping @MainActor (_ error: any Error, _ name: String, _ step: String) -> Void,
            sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
        ) {
            self.permission = permission
            self.token = token
            self.locale = locale
            self.report = report
            self.sleep = sleep
        }
    }

    static let retryFirst: TimeInterval = 30
    static let retryMax: TimeInterval = 15 * 60
    static let debounce: TimeInterval = 1

    @ObservationIgnored public let spec: Spec
    @ObservationIgnored private let device: Device

    public private(set) var status = PushSyncStatus.ok

    @ObservationIgnored private var inFlight: Task<Bool, Never>?
    @ObservationIgnored private var pending = false
    @ObservationIgnored private(set) var needsRetry = false
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private(set) var retryDelay = PushSubscriptionSync.retryFirst
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    /// The permission the last sync saw, so a change in iOS Settings is noticed on return
    @ObservationIgnored private var lastPermission: PushPermission?
    @ObservationIgnored private var isActive = true

    public init(spec: Spec, device: Device) {
        self.spec = spec
        self.device = device
    }

    /// There's a list to send, or a subscription to drop
    public var isWanted: Bool { spec.hasItems() || spec.registeredToken() != nil }

    // MARK: Triggers

    /// At launch, once the settings are read
    public func start() {
        if isWanted { Task { await sync() } }
    }

    /// The list changed: synced a second later, so a run of taps sends once
    public func itemsChanged() {
        debounceTask?.cancel()
        debounceTask = Task { [device] in
            guard (try? await device.sleep(Self.debounce)) != nil, !Task.isCancelled else { return }
            await self.sync()
        }
    }

    public func tokenChanged() {
        if isWanted { Task { await sync() } }
    }

    /// Back online: a sync that failed for want of a network goes through now
    public func networkRestored() {
        if needsRetry { Task { await sync() } }
    }

    public func appDidBecomeActive() async {
        isActive = true
        guard isWanted else { return }
        // The permission may have changed in iOS Settings meanwhile
        let permissionChanged = await device.permission() != lastPermission
        if needsRetry || permissionChanged { await sync() }
    }

    /// No retries in the background; coming back retries
    public func appDidResignActive() {
        isActive = false
        retryTask?.cancel()
        retryTask = nil
    }

    // MARK: Sync

    /// Sends the list now, joining a sync in flight (which then runs once more). Returns whether it went through.
    @discardableResult
    public func sync() async -> Bool {
        if let inFlight {
            pending = true
            return await inFlight.value
        }
        retryTask?.cancel()
        retryTask = nil
        let task = Task { await syncOnce() }
        inFlight = task
        let ok = await task.value
        needsRetry = !ok
        if ok { retryDelay = Self.retryFirst } else if !pending { scheduleRetry() }
        inFlight = nil
        if pending {
            pending = false
            Task { await sync() }
        }
        return ok
    }

    private func scheduleRetry() {
        guard retryTask == nil, isActive else { return }
        let delay = retryDelay
        retryDelay = min(retryDelay * 2, Self.retryMax)
        retryTask = Task { [device] in
            guard (try? await device.sleep(delay)) != nil, !Task.isCancelled else { return }
            self.retryTask = nil
            await self.sync()
        }
    }

    /// DELETE the subscription the server holds, under the token it was made with
    private func dropFromServer(_ heldToken: String) async throws {
        // "": held under a token an older build didn't keep, so the current one is assumed
        var token = heldToken
        if token.isEmpty { token = try await device.token() }
        try await spec.unsubscribe(token)
        spec.setRegisteredToken(nil)
    }

    private func syncOnce() async -> Bool {
        let heldToken = spec.registeredToken()
        do {
            if !spec.hasItems() {
                if let heldToken { try await dropFromServer(heldToken) }
                status = .ok
                return true
            }

            let permission = await device.permission()
            lastPermission = permission
            if permission != .granted {
                // Nothing could be shown: the server stops pushing until the permission is back
                if let heldToken { try await dropFromServer(heldToken) }
                status = .noPermission
                return true
            }

            let token: String
            do {
                token = try await device.token()
            } catch {
                // No token (a simulator, APNs unreachable): reported, and retried
                device.report(error, spec.name, "push_token")
                status = .failed
                return false
            }
            try await spec.subscribe(PushDevice(token: token, locale: device.locale()))
            // A subscription left under an older token would go on being pushed to until APNs rejects it
            if let heldToken, !heldToken.isEmpty, heldToken != token { try? await spec.unsubscribe(heldToken) }
            spec.setRegisteredToken(token)
            status = .ok
            return true
        } catch {
            let offline = Self.isOffline(error)
            // Refused by the server (a bad request, say) or anything unexpected is worth a report
            if !offline && !Self.isServerTrouble(error) { device.report(error, spec.name, "sync") }
            status = offline ? .offline : .failed
            return false
        }
    }

    /// No answer at all: the device is offline, or the server unreachable
    static func isOffline(_ error: any Error) -> Bool {
        if case .transport = error as? APIError { return true }
        return false
    }

    /// A passing trouble of the server's (down, overloaded, rate-limited): retried quietly, not reported
    static func isServerTrouble(_ error: any Error) -> Bool {
        if case .httpStatus(let status, _) = error as? APIError { return status >= 500 || status == 429 }
        return false
    }
}

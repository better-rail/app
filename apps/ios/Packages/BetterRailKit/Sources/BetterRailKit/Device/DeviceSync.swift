import CryptoKit
import Foundation

/// The `/device` calls the sync makes; `DeviceAPI` is the real one.
public protocol DeviceSyncBackend: Sendable {
    func syncDevice(body: Data) async throws
    func deleteDevice() async throws
}

extension DeviceAPI: DeviceSyncBackend {}

/// What the sync may send, given what's known about the saved rides and the identity.
public enum DeviceSyncAuthority: Sendable, Hashable {
    /// The rides or the identity aren't known yet: send nothing
    case held
    /// The saved rides are the rider's: PUT, or DELETE when there are none
    case full
    /// The RN rides couldn't be read and were given up: PUT the native rides, never DELETE, since the server may still
    /// hold the RN ones
    case withoutDelete
}

/// Where the hash of the state the server last accepted is kept (RN's `device_last_sync` key). As RN's storage, an
/// unreadable value reads as nil (one extra sync) and a failed write is dropped.
public protocol LastSyncStore: Sendable {
    func load() async -> String?
    func save(_ hash: String?) async
}

/// What the state needs besides the rides, read only when there are rides to sync.
public struct DeviceSyncInputs: Sendable, Hashable {
    public var locale: AppLanguage
    public var appVersion: String
    public var apnsToken: String
    public var pushToStartToken: String?

    public init(locale: AppLanguage, appVersion: String, apnsToken: String, pushToStartToken: String?) {
        self.locale = locale
        self.appVersion = appVersion
        self.apnsToken = apnsToken
        self.pushToStartToken = pushToStartToken
    }
}

/// Keeps the server's copy of this device (its recurring rides and push token) up to date (`device-sync.ts`).
///
/// Only a device with recurring rides talks to `/device`: the first saved ride creates the identity, a change to what
/// the server holds (rides, push token, language, app version) syncs it, and removing the last ride deletes it.
/// Nothing changed means no request, so syncing on every launch and foreground is cheap.
public actor DeviceSync {
    public enum Outcome: Sendable, Equatable {
        /// `authority` held it: nothing was sent. Sync again once it allows it.
        case held
        /// No rides: the device was deleted on the server, if it was ever there
        case deleted
        /// The server already holds this state
        case unchanged
        case synced
    }

    /// After a failed sync, try again after these delays; past them, the next change or foreground does
    static let retryDelays: [Duration] = [.seconds(30), .seconds(120), .seconds(600)]

    private let backend: any DeviceSyncBackend
    private let identities: DeviceIdentityStore
    private let lastSync: any LastSyncStore
    private let authority: @Sendable () async -> DeviceSyncAuthority
    private let rides: @Sendable () async throws -> [RecurringRide]
    private let inputs: @Sendable () async throws -> DeviceSyncInputs
    private let sleep: @Sendable (Duration) async throws -> Void

    private var tail: Task<Result<Outcome, any Error>, Never>?
    /// The queued pass that hasn't read the state yet: a request made meanwhile joins it
    private var waiting: Task<Result<Outcome, any Error>, Never>?
    private var waitingResetsRetries = false
    private var retry: Task<Void, Never>?
    private var retryAttempt = 0

    /// - Parameters:
    ///   - authority: whether the saved recurring rides and the identity are the rider's (imported, known to be absent,
    ///     or erased by a reset). RN deletes the device when the ride list is empty, so an unread list must never look
    ///     empty.
    ///   - rides: the saved rides, from a read that throws rather than reading as empty
    ///     (`RecurringRidesStore.loadedRides()`)
    public init(
        backend: any DeviceSyncBackend, identities: DeviceIdentityStore, lastSync: any LastSyncStore,
        authority: @escaping @Sendable () async -> DeviceSyncAuthority,
        rides: @escaping @Sendable () async throws -> [RecurringRide],
        inputs: @escaping @Sendable () async throws -> DeviceSyncInputs,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.backend = backend
        self.identities = identities
        self.lastSync = lastSync
        self.authority = authority
        self.rides = rides
        self.inputs = inputs
        self.sleep = sleep
    }

    /// One sync pass (RN `syncNow`). Only the queue runs it: actors are reentrant, so two passes could otherwise
    /// interleave and an older pass DELETE after a newer one PUT.
    private func pass() async throws -> Outcome {
        let authority = await authority()
        guard authority != .held else { return .held }

        let current = try await rides()
        if current.isEmpty {
            guard authority == .full else { return .held }
            // Nothing to remind about: forget the device on the server too, if it was ever there
            if try await identities.peek() != nil { try await backend.deleteDevice() }
            await lastSync.save(nil)
            return .deleted
        }

        let input = try await inputs()
        let state = DeviceSyncState(
            locale: input.locale, appVersion: input.appVersion, apnsToken: input.apnsToken,
            pushToStartToken: input.pushToStartToken, recurringRides: current
        )
        let body = state.json()
        let hash = Self.sha256Hex(body)
        if await lastSync.load() == hash, try await identities.peek() != nil { return .unchanged }

        try await backend.syncDevice(body: body)
        await lastSync.save(hash)
        return .synced
    }

    /// Syncs the device, one pass at a time. A failed sync stays unsynced and is retried a few times. Pass
    /// `resetRetries` on foreground, so a sync that ran out of retries gets them back. Requests made before the queued
    /// pass starts share it, so a foreground, a due retry and a ride or token change send one request.
    @discardableResult
    public func sync(resetRetries: Bool = false) -> Task<Result<Outcome, any Error>, Never> {
        retry?.cancel()
        if resetRetries { waitingResetsRetries = true }
        if let waiting { return waiting }
        let previous = tail
        let task = Task {
            _ = await previous?.value
            return await self.runPass()
        }
        waiting = task
        tail = task
        return task
    }

    /// Queues a sync like `sync` and waits for its outcome.
    public func syncNow(resetRetries: Bool = false) async throws -> Outcome {
        try await sync(resetRetries: resetRetries).value.get()
    }

    private func runPass() async -> Result<Outcome, any Error> {
        waiting = nil
        if waitingResetsRetries { retryAttempt = 0 }
        waitingResetsRetries = false
        do {
            let outcome = try await pass()
            retryAttempt = 0
            return .success(outcome)
        } catch {
            // A pass queued meanwhile is the retry
            if waiting == nil, retryAttempt < Self.retryDelays.count {
                let delay = Self.retryDelays[retryAttempt]
                retryAttempt += 1
                retry = Task { [sleep] in
                    guard (try? await sleep(delay)) != nil, !Task.isCancelled else { return }
                    self.sync()
                }
            }
            return .failure(error)
        }
    }

    /// Lowercase hex SHA-256 of the state's JSON (`Crypto.digestStringAsync`)
    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

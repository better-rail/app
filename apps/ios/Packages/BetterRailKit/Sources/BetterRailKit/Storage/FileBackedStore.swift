import Foundation
import Observation

/// A file's contents on the main actor, for views to observe. Changes apply in memory at once and are written in the
/// order they were made; `save()` waits until they're on disk. The app is the only writer.
///
/// Nothing is written until the file was read: a store that's unreadable or unavailable throws instead of starting
/// empty, and stays so until `load()` succeeds or an explicit `reset()`.
@MainActor
@Observable
public final class FileBackedStore<Payload: Codable & Sendable & Equatable> {
    public enum Status: Sendable, Equatable {
        case notLoaded
        case ready
        /// The file can't be decoded. It's kept until `reset()`.
        case unreadable
        /// The file can't be read yet (before the first unlock): `load()` again later
        case unavailable
    }

    public private(set) var value: Payload
    public private(set) var status: Status = .notLoaded
    /// The rider changed this store in this app; a legacy import merges instead of replacing
    public private(set) var hasNativeEdits = false
    /// The last write's error, until a write succeeds; the next change writes the whole store again
    public private(set) var writeError: (any Error)?

    @ObservationIgnored private let file: VersionedFile<Payload>
    @ObservationIgnored private let initial: Payload
    /// Housekeeping on the loaded value (dropping expired items), not a native edit
    @ObservationIgnored private let prepare: @MainActor (inout Payload) -> Void
    @ObservationIgnored private var lastWrite: Task<Void, any Error>?
    @ObservationIgnored private var importsClosed = false
    /// Goes up with every reset: work started before one (a read, a write) can't land after it
    @ObservationIgnored public private(set) var generation = 0
    @ObservationIgnored private var isResetting = false

    public init(
        file: VersionedFile<Payload>, initial: Payload, prepare: @escaping @MainActor (inout Payload) -> Void = { _ in }
    ) {
        self.file = file
        self.initial = initial
        self.prepare = prepare
        self.value = initial
    }

    public var fileURL: URL? { file.url }

    /// Reads the file, unless it was already read. Call again after `.unavailable`.
    public func load() async {
        guard status != .ready, !isResetting else { return }
        let started = generation
        let contents: StoredContents<Payload>
        do {
            contents = try await file.read()
        } catch StoreError.unreadable {
            if status != .ready, started == generation { status = .unreadable }
            return
        } catch {
            if status != .ready, started == generation { status = .unavailable }
            return
        }
        // Another load or a reset got there first
        guard status != .ready, started == generation else { return }
        switch contents {
        case .missing:
            value = initial
            hasNativeEdits = false
        case .stored(let payload, let nativeEdited):
            value = payload
            hasNativeEdits = nativeEdited
        }
        prepare(&value)
        status = .ready
    }

    /// Changes the value. `nativeEdit: false` is for housekeeping the rider didn't ask for.
    @discardableResult
    public func update<T>(nativeEdit: Bool = true, _ body: (inout Payload) throws -> T) throws -> T {
        try requireReady()
        var next = value
        let result = try body(&next)
        guard next != value else { return result }
        value = next
        if nativeEdit { hasNativeEdits = true }
        enqueueWrite()
        return result
    }

    /// Waits until every change made so far is on disk, writing the store again if the last write failed.
    public func save() async throws {
        if writeError != nil, status == .ready, !isResetting { enqueueWrite() }
        try await lastWrite?.value
    }

    /// Writes a legacy import: as is when the rider hasn't changed the store natively, else through `merge`, which
    /// must keep the rider's data. Returns once the import is on disk.
    public func importLegacy(
        _ imported: Payload, merge: (_ native: Payload, _ imported: Payload) -> Payload
    ) async throws -> ImportOutcome {
        if status != .ready { await load() }
        guard !importsClosed, !isResetting else { throw StoreError.importClosed }
        try requireReady()

        let outcome: ImportOutcome
        if hasNativeEdits {
            let merged = merge(value, imported)
            outcome = merged == value ? .keptNative : .merged
            value = merged
        } else {
            value = imported
            outcome = .imported
        }
        enqueueWrite()
        try await save()
        return outcome
    }

    /// Deletes the file and starts empty, even an unreadable store. Imports are refused from then on in this process.
    /// Changes are refused until the removal is done.
    public func reset() async throws {
        importsClosed = true
        isResetting = true
        generation += 1
        defer { isResetting = false }
        value = initial
        hasNativeEdits = false
        writeError = nil
        // After any write in flight, so it can't land after the removal
        let previous = lastWrite
        let file = file
        let removal = Task {
            _ = await previous?.result
            try await file.remove()
        }
        lastWrite = removal
        try await removal.value
        status = .ready
    }

    private func requireReady() throws {
        if isResetting { throw StoreError.resetting }
        switch status {
        case .ready: return
        case .notLoaded: throw StoreError.notLoaded
        case .unreadable: throw StoreError.unreadable
        case .unavailable: throw StoreError.unavailable
        }
    }

    private func enqueueWrite() {
        let previous = lastWrite
        let payload = value
        let edited = hasNativeEdits
        let file = file
        let started = generation
        lastWrite = Task {
            _ = await previous?.result
            // A reset since erased this change
            guard started == self.generation else { return }
            do {
                try await file.write(payload, nativeEdited: edited)
                self.writeError = nil
            } catch {
                self.writeError = error
                throw error
            }
        }
    }
}

/// A domain store over one `FileBackedStore`
@MainActor
public protocol PersistentStore: AnyObject {
    associatedtype Payload: Codable & Sendable & Equatable
    var storage: FileBackedStore<Payload> { get }
}

extension PersistentStore {
    public var status: FileBackedStore<Payload>.Status { storage.status }
    public var hasNativeEdits: Bool { storage.hasNativeEdits }
    public func load() async { await storage.load() }
    public func save() async throws { try await storage.save() }
    public func reset() async throws { try await storage.reset() }
}

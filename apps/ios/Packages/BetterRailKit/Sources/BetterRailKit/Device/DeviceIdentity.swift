import Foundation

/// The device's anonymous identity for the server's per-device state (`identity.ts`).
///
/// No account: the app makes up a random device id and a secret the first time it needs them and keeps both in the
/// Keychain. The server keeps only the secret's hash, and the first sync under an id claims it. Neither value may be
/// sent to analytics or crash reports, logged, or put in a URL.
public struct DeviceIdentity: Sendable, Codable, Hashable {
    public var deviceId: String
    public var secret: String

    public init(deviceId: String, secret: String) {
        self.deviceId = deviceId
        self.secret = secret
    }

    /// A lowercase v4 UUID and 32 random bytes in hex.
    public static func make() -> DeviceIdentity {
        var generator = SystemRandomNumberGenerator()
        let secret = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }
        return DeviceIdentity(deviceId: UUID().uuidString.lowercased(), secret: secret.joined())
    }

    var isValid: Bool {
        deviceId.wholeMatch(of: /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/) != nil
            && secret.wholeMatch(of: /[0-9a-f]{64}/) != nil
    }

    /// The stored JSON, as RN's `JSON.stringify` wrote it
    func encoded() -> Data {
        Data(#"{"deviceId":"\#(deviceId)","secret":"\#(secret)"}"#.utf8)
    }

    /// Nil for anything but a valid identity, as RN's `readIdentity`
    static func decode(_ data: Data) -> DeviceIdentity? {
        guard let identity = try? JSONDecoder().decode(DeviceIdentity.self, from: data), identity.isValid else {
            return nil
        }
        return identity
    }
}

public enum KeychainError: Error, Sendable, Equatable {
    /// Protected data isn't available yet (`errSecInteractionNotAllowed`, before the first unlock): retry later, and
    /// never take the item as missing
    case locked
    case status(Int32)
}

/// One Keychain item. `read` returns nil only when the item doesn't exist.
public protocol SecureItemStore: Sendable {
    func read() throws(KeychainError) -> Data?
    func write(_ data: Data) throws(KeychainError)
    func delete() throws(KeychainError)
}

/// Reads, creates and forgets the identity. A locked Keychain throws, so the caller retries instead of making a new one.
public actor DeviceIdentityStore {
    private let item: any SecureItemStore

    public init(item: any SecureItemStore) {
        self.item = item
    }

    /// The stored identity, without creating one (`peekDeviceIdentity`).
    public func peek() throws(KeychainError) -> DeviceIdentity? {
        try item.read().flatMap(DeviceIdentity.decode)
    }

    /// The device's identity, created and stored on first use (`getDeviceIdentity`). The actor runs one call at a
    /// time, so concurrent first calls share one creation.
    public func identity() throws(KeychainError) -> DeviceIdentity {
        if let stored = try peek() { return stored }
        let identity = DeviceIdentity.make()
        try item.write(identity.encoded())
        return identity
    }

    /// Forget the identity (after "delete my data"); the next `identity()` makes a new one.
    public func clear() throws(KeychainError) {
        try item.delete()
    }
}

/// What reading a piece of the RN app's data found. Only `absent` means "nothing to import": `unreadable` and `locked`
/// stay pending, so the importer never takes them for empty (an empty ride list would delete the device).
public enum LegacyRead<Value: Sendable>: Sendable {
    /// The RN app never wrote it
    case absent
    case present(Value)
    /// Written but corrupt; a later launch may retry and eventually give up
    case unreadable(reason: String)
    /// Protected data isn't available yet (a background launch before first unlock). Never counts as an attempt.
    case locked

    public var value: Value? {
        if case .present(let value) = self { value } else { nil }
    }

    public var status: LegacyReadStatus {
        switch self {
        case .absent: .absent
        case .present: .present
        case .unreadable: .unreadable
        case .locked: .locked
        }
    }
}

extension LegacyRead: Equatable where Value: Equatable {}

public enum LegacyReadStatus: String, Sendable, Hashable {
    case absent, present, unreadable, locked
}

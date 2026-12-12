import Foundation

/// `["fare", originId, destinationId]` (`fares-screen.tsx`); nil when the server has no fare for the pair.
public struct RouteFareKey: QueryKey {
    public typealias Value = RouteFare?
    public static let queryName = "fare"

    public var originId: String
    public var destinationId: String

    public init(originId: String, destinationId: String) {
        self.originId = originId
        self.destinationId = destinationId
    }
}

/// `["fareProfiles"]`
public struct FareProfilesKey: QueryKey {
    public typealias Value = [FareProfile]
    public static let queryName = "fareProfiles"

    public init() {}
}

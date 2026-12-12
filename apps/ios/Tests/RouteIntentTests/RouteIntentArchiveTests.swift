import Foundation
import Intents
import Testing

@testable import BetterRail

/// A placed widget's configuration is a keyed archive of `RouteIntent` that the RN build wrote. It must keep decoding
/// after the move: the class archives under its unqualified Objective-C name, not a module-qualified Swift one.
/// Xcode's generated intent classes don't adopt secure coding, so the archive isn't secure, as in RN.
struct RouteIntentArchiveTests {
    @Test func archivesUnderTheShippingClassNameAndDecodes() throws {
        let intent = RouteIntent()
        intent.origin = INStation(identifier: "4600", display: "Tel Aviv - HaShalom")
        intent.destination = INStation(identifier: "680", display: "Jerusalem - Yitzhak Navon")
        intent.label = "Home"

        let data = try NSKeyedArchiver.archivedData(withRootObject: intent, requiringSecureCoding: false)
        let archive = try #require(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let objects = try #require(archive["$objects"] as? [Any])
        let classNames = objects.compactMap { ($0 as? [String: Any])?["$classname"] as? String }
        #expect(classNames.contains("RouteIntent"))
        #expect(!classNames.contains { $0.contains(".") })

        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let decoded = try #require(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? RouteIntent)
        #expect(decoded.origin?.identifier == "4600")
        #expect(decoded.destination?.identifier == "680")
        #expect(decoded.label == "Home")
    }
}

import Foundation
import Testing

@testable import BetterRailKit

/// `use-vouchers-enabled.ts` and `use-force-update.ts`, as Android's FeatureFlagsTest
struct FeatureFlagsTests {
    @Test func vouchersStayOnUntilFlagsLoadThenAMissingFlagTurnsThemOff() {
        #expect(FeatureFlagSnapshot().vouchersEnabled)
        // The SDK returns undefined for an empty flag map
        #expect(FeatureFlagSnapshot(loaded: true).vouchersEnabled)
        #expect(!FeatureFlagSnapshot(loaded: true, values: ["force-app-update": .bool(true)]).vouchersEnabled)
        #expect(!FeatureFlagSnapshot(loaded: true, values: ["jerusalem-vouchers": .bool(false)]).vouchersEnabled)
        #expect(FeatureFlagSnapshot(loaded: true, values: ["jerusalem-vouchers": .bool(true)]).vouchersEnabled)
        #expect(FeatureFlagSnapshot(loaded: true, values: ["jerusalem-vouchers": .variant("test")]).vouchersEnabled)
    }

    @Test func anUpdateIsRequiredOnlyBelowThePayloadsVersion() {
        func flags(_ payload: String?) -> FeatureFlagSnapshot {
            FeatureFlagSnapshot(
                loaded: true, values: ["force-app-update": .bool(true)],
                payloads: payload.map { ["force-app-update": $0] } ?? [:]
            )
        }
        #expect(flags("\"3.0.1\"").isUpdateRequired(appVersion: "3.0.0"))
        // Text that isn't JSON is read as is
        #expect(flags("3.1.0").isUpdateRequired(appVersion: "3.0.9"))
        #expect(!flags("\"3.0.0\"").isUpdateRequired(appVersion: "3.0.0"))
        #expect(!flags("\"2.9\"").isUpdateRequired(appVersion: "3.0.0"))
        // Only a string payload counts
        #expect(!flags("4").isUpdateRequired(appVersion: "3.0.0"))
        #expect(!flags(nil).isUpdateRequired(appVersion: "1.0.0"))
        #expect(!flags("\"\"").isUpdateRequired(appVersion: "1.0.0"))
        // As RN's Number(): a part that isn't a number never decides
        #expect(!flags("\"3.1.0\"").isUpdateRequired(appVersion: "3.x.0"))
    }
}

/// `ride-errors.test.ts`
struct RideStartErrorTests {
    @Test func anIOSStartThatGotNoResponseIsAnAPIFailureReportedAsAWarning() {
        let error = RideStartError(.noResponse(urlErrorCode: -1001))
        #expect(error.stage == .api)
        #expect(RideStartError.level(for: error) == .warning)
    }

    @Test func onlyFixableFailuresAreErrors() {
        #expect(RideStartError.level(for: RideStartError(.activitiesDisabled)) == .warning)
        #expect(
            RideStartError.level(for: RideStartError(.serverRejected(status: 400, reason: "ride_in_past"))) == .warning)
        let rejected = RideStartError(.serverRejected(status: 500, reason: "internal_error"))
        #expect(RideStartError.level(for: rejected) == .error)
        #expect(
            RideStartError.tags(for: rejected) == [
                "ride_start_stage": "api", "ride_start_status": "500", "ride_start_reason": "internal_error",
            ])
        #expect(RideStartError.level(for: RideStartError(.pushTokenTimeout)) == .error)
        #expect(RideStartError.level(for: CancellationError()) == .error)
        #expect(RideStartError.tags(for: CancellationError())["ride_start_stage"] == "unknown")
    }

    @Test func readsTheServersReasonFromAnHTTPFailure() {
        let error = RideStartError(apiError: .httpStatus(422, body: Data(#"{"reason":"ride_in_future"}"#.utf8)))
        #expect(error.status == 422 && error.serverReason == "ride_in_future")
        #expect(RideStartError.level(for: error) == .warning)
        #expect(
            RideStartError.level(for: RideStartError(apiError: .transport(URLError(.notConnectedToInternet))))
                == .warning)
    }
}

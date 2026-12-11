import BetterRailKit
import Foundation
import Observation

/// The planner's date and date type, in memory as in RN's route plan store. Its stations live in `SettingsStore`.
@MainActor
@Observable
final class PlannerState {
    var date = Date.now
    var dateType = DateType.departure
}

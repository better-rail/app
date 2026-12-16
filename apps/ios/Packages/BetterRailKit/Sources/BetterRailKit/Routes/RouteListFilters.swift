import Foundation

extension AppSettings {
    /// How many route list filters are on, for the menu's badge (`activeFilterCount` in `settings.ts`)
    public var activeFilterCount: Int {
        (hideSlowTrains ? 1 : 0) + (maxChanges != nil ? 1 : 0)
    }
}

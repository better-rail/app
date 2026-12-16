import Foundation

/// Which way a train runs (`direction-helpers.ts`).
public enum TrainHeading: String, Sendable, Hashable {
    case north = "N"
    case south = "S"
}

extension Stations {
    /// North or south by the train's whole run rather than the boarding stop: platform bearings and short legs both
    /// mislead (`getTrainHeading`). Nil when an end is unknown or the run starts and ends at the same station.
    public func heading(ofRun stationIds: [Int]) -> TrainHeading? {
        guard let firstId = stationIds.first, let lastId = stationIds.last, let from = self[firstId],
            let to = self[lastId], from.id != to.id
        else { return nil }
        return to.lat > from.lat ? .north : .south
    }
}

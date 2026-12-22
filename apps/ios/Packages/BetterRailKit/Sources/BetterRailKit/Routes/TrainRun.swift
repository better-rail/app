extension Train {
    /// The stations before the rider's, and after them; none for a run that doesn't hold both. The Android app's is in
    /// `TrainRun.kt`.
    public var stationsOutsideJourney: (before: [RouteStation], after: [RouteStation]) {
        guard let origin = routeStations.firstIndex(where: { $0.stationId == originStationId }),
            let destination = routeStations.firstIndex(where: { $0.stationId == destinationStationId }),
            origin < destination
        else { return ([], []) }
        return (Array(routeStations[..<origin]), Array(routeStations[(destination + 1)...]))
    }
}

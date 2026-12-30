import BetterRailKit
import BetterRailTracks
import BetterRailUI
import MapKit

/// The stations an announced change closes and the ones trains turn back at meanwhile, ringed and named over the map's
/// lines while it is open, as on the phone's map
struct UpdateMarks {
    /// What they are drawn from: the names have their places at one zoom
    struct Key: Hashable {
        let update: ServiceUpdate?
        let metersPerPoint: Double
        let language: AppLanguage
        let hasLines: Bool
        /// Not with the change open in the card over the map: the strip beside that is too narrow for names
        let isNamed: Bool
    }

    let endpoints: [MapEndpoint]

    /// Nil for a change that closes nothing
    @MainActor init?(_ key: Key, model: ServiceMapModel) {
        guard let update = key.update, update.hasClosures, let stations = try? Stations.current.get() else { return nil }
        var rings: [(id: String, ring: MapEndpoint.Ring)] = []
        for line in update.lines {
            let running = update.runningSegments(on: line)
            for id in update.markedStations(on: line) {
                let runs = !update.closedStationIds.contains(id) && running.contains { $0.contains(id) }
                if let index = rings.firstIndex(where: { $0.id == id }) {
                    if runs { rings[index].ring = .shared }
                } else {
                    rings.append((id, runs ? .line(line.fill.color) : .closed))
                }
            }
        }
        let marks = rings.compactMap { id, ring -> MapEndpoint? in
            guard let coordinate = Int(id).flatMap(model.coordinate(ofStation:)), let station = stations[id] else { return nil }
            return MapEndpoint(id: id, text: station.shortName(in: key.language), coordinate: coordinate, ring: ring)
        }
        guard key.isNamed else {
            endpoints = marks
            return
        }
        let paths = update.lines.compactMap { model.line($0.id)?.coordinates }
        endpoints =
            StillMapFrame(around: paths.flatMap(\.self), metersPerPoint: key.metersPerPoint)?
            .labelled(marks, clearOf: paths, top: 0) ?? marks
    }

    /// The stations it marks and names itself
    var stationIds: Set<Int> { Set(endpoints.compactMap { Int($0.id) }) }
}

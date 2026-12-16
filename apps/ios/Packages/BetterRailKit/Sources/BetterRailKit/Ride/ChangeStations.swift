import Foundation

/// How far the rider walks between trains at a change station, when it's no more than crossing the platform.
public enum PlatformChange: String, Sendable, Hashable {
    case same, across
}

/// Other stations to change trains at (`alternative-change-stations.ts`).
public enum ChangeStations {
    private static let minConnectionMinutes: Double = 5
    private static let minConnectionSamePlatformMinutes: Double = 4
    private static let dayMinutes: Double = 24 * 60
    private static let savidorStationId = 3700

    /// Stops both trains share between boarding and alighting where the change can be made, minus the current one.
    public static func alternativeChangeStations(_ first: Train, _ second: Train) -> [String] {
        let firstRun = first.routeStations.map(\.stationId)
        let secondRun = second.routeStations.map(\.stationId)
        let boardAt = firstRun.firstIndex(of: first.originStationId) ?? -1
        let alightAt = secondRun.firstIndex(of: second.destinationStationId)
        let afterBoarding = firstRun.dropFirst(boardAt + 1)
        let beforeAlighting = Set(alightAt.map { secondRun.prefix($0) } ?? secondRun[...])
        return
            afterBoarding
            .filter { $0 != first.destinationStationId && beforeAlighting.contains($0) }
            .filter { canConnect(first, second, at: $0) }
            .map(String.init)
    }

    /// The station the onward train starts its run from, where it usually waits at the platform before leaving.
    public static func trainStartStation(_ train: Train) -> String? {
        guard !train.isCancelled else { return nil }
        return train.routeStations.first { !$0.cancelled }.map { String($0.stationId) }
    }

    /// How far the rider walks between trains at each station, when it's no more than crossing the platform.
    public static func easyPlatformChanges(
        _ first: Train, _ second: Train, stationIds: [String]
    ) -> [String: PlatformChange] {
        func platform(_ train: Train, _ stationId: String) -> Int? {
            train.routeStations.first { String($0.stationId) == stationId }?.platform
        }
        var changes: [String: PlatformChange] = [:]
        for id in stationIds {
            guard let off = platform(first, id), let on = platform(second, id), off != 0, on != 0 else { continue }
            if off == on {
                changes[id] = .same
            } else if IslandPlatforms.acrossTheIsland(stationId: id, off, on) {
                changes[id] = .across
            }
        }
        return changes
    }

    // Whether the second train leaves the station late enough to be caught off the first
    private static func canConnect(_ first: Train, _ second: Train, at stationId: Int) -> Bool {
        guard let off = first.routeStations.first(where: { $0.stationId == stationId }),
            let on = second.routeStations.first(where: { $0.stationId == stationId }),
            let offAt = minutesOfDay(off.arrivalTime), let onAt = minutesOfDay(on.arrivalTime)
        else { return true }

        // Past midnight the clock wraps, so a gap over half a day means the second train left first
        let wait = (onAt - offAt + dayMinutes).truncatingRemainder(dividingBy: dayMinutes)
        if wait > dayMinutes / 2 { return false }
        // Same rule as the server's planner: known platforms, and only Savidor's islands count as staying put
        let stayingPut =
            off.platform > 0 && on.platform > 0
            && (off.platform == on.platform
                || (stationId == savidorStationId
                    && IslandPlatforms.acrossTheIsland(stationId: String(stationId), off.platform, on.platform)))
        return wait >= (stayingPut ? minConnectionSamePlatformMinutes : minConnectionMinutes)
    }

    /// "HH:mm" as minutes of the day, reading each part as JavaScript's `Number` does.
    private static func minutesOfDay(_ time: String) -> Double? {
        let parts = time.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 2, let hours = jsNumber(parts[0]), let minutes = jsNumber(parts[1]) else { return nil }
        return hours * 60 + minutes
    }

    /// A finite `Number(text)`; JavaScript reads blank text as 0.
    private static func jsNumber(_ text: Substring) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return 0 }
        return Double(trimmed).flatMap { $0.isFinite ? $0 : nil }
    }
}

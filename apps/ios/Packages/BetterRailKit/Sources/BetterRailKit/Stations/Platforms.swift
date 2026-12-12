/// Platforms sharing one island, so switching between them is a walk across the platform (`island-platforms.ts`).
/// The table is generated into `Generated/IslandPlatforms.swift`.
public enum IslandPlatforms {
    public static func acrossTheIsland(stationId: String, _ a: Int, _ b: Int) -> Bool {
        guard a != b else { return false }
        return pairs[stationId]?.contains { pair in [pair.0, pair.1].contains(a) && [pair.0, pair.1].contains(b) } ?? false
    }
}

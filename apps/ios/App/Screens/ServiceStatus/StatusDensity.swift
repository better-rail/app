/// How much a service status panel shows.
enum StatusDensity: Sendable, Hashable {
    /// The glanceable cut for a narrow card floating over the map: what is wrong and where, without the photo, the
    /// tables, the maps or the alerts editor
    case compact
    /// The RN screen as it is
    case full
}

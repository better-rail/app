import Foundation

/// Which of the picked stations the alternative ones replace, for a run's title and subtitle and the per-train station
/// labels (`ReplacedStations` in `RouteLogic.kt`).
public enum ReplacedStations: Sendable, Hashable {
    case origin, destination, both
}

extension AlternativeStations {
    public func replaced(originId: String, destinationId: String) -> ReplacedStations {
        let origin = self.originId != originId
        let destination = self.destinationId != destinationId
        if origin && destination { return .both }
        return origin ? .origin : .destination
    }

    /// The name a train's card gives the open station in its small departure / arrival label: the part after the
    /// city when both names share it, so "Savidor Center" rather than "Tel Aviv - Savidor Center" next to the picked
    /// "Tel Aviv - HaShalom". Each name is split at its first " - " or " – "; the shared city must match after trimming,
    /// and the open station's rest must have two words or more ("Hadera - West" keeps its full name, as "West" alone
    /// says little). Otherwise the open station's full name. Keep in step with the web's `stationLabelName` and Android.
    public static func labelName(of openName: String, replacing pickedName: String) -> String {
        let fullName = openName.trimmingCharacters(in: .whitespaces)
        guard let open = splitAtCity(openName), let picked = splitAtCity(pickedName),
            open.city.trimmingCharacters(in: .whitespaces) == picked.city.trimmingCharacters(in: .whitespaces)
        else { return fullName }
        let rest = open.rest.trimmingCharacters(in: .whitespaces)
        return rest.split(whereSeparator: \.isWhitespace).count >= 2 ? rest : fullName
    }

    /// The name before and after the first " - " or " – " separator
    private static func splitAtCity(_ name: String) -> (city: Substring, rest: Substring)? {
        let separators = [" - ", " – "].compactMap { name.range(of: $0) }
        guard let first = separators.min(by: { $0.lowerBound < $1.lowerBound }) else { return nil }
        return (name[..<first.lowerBound], name[first.upperBound...])
    }
}

extension Stations {
    /// `AlternativeStations.labelName` for station ids in `language`; nil when the open station is unknown, and its
    /// full name when the picked one is.
    public func alternativeLabelName(of openId: String, replacing pickedId: String, in language: AppLanguage)
        -> String?
    {
        guard let open = self[openId]?.name(in: language) else { return nil }
        guard let picked = self[pickedId]?.name(in: language) else { return open }
        return AlternativeStations.labelName(of: open, replacing: picked)
    }
}

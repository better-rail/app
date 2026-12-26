import BetterRailKit
import Foundation

/// The service status screens' words, in the rider's language (`service-status-text.ts`, and the text helpers of
/// `components/entrance-card.tsx`). A line goes by its name: its id is internal and never shown.
public struct ServiceStatusText {
    public var language: AppLanguage
    public var stations: Stations
    public var bundle: Bundle

    /// - Parameter bundle: the strings to read; the language's own when nil
    public init(language: AppLanguage, stations: Stations, bundle: Bundle? = nil) {
        self.language = language
        self.stations = stations
        self.bundle = bundle ?? Localized.bundle(for: language)
    }

    private func string(_ key: String, _ arguments: any CustomStringConvertible...) -> String {
        let format = bundle.localizedString(forKey: key, value: nil, table: "Localizable")
        guard !arguments.isEmpty else { return format }
        return String(
            format: format, locale: Localized.locale, arguments: arguments.map { String(describing: $0) as NSString })
    }

    /// The station's name, or its id for one this build doesn't know (`stationName`)
    public func stationName(_ id: String) -> String { stations[id]?.name(in: language) ?? id }

    // MARK: Lines and levels

    /// The line's name, falling back to what the server sent for a line this build doesn't know (`lineName`)
    public func lineName(_ status: LineStatus) -> String {
        if let line = RailLines.line(status.lineId) { return line.name(in: language) }
        guard let echo = status.line else { return "" }
        return language == .hebrew ? echo.name.he : echo.name.en
    }

    public func levelLabel(_ level: ServiceStatusLevel) -> String { string("serviceStatus.levels.\(level.rawValue)") }

    /// The whole network in a line: how many lines are disrupted, that all is well, or that nothing runs
    public func networkHeadline(_ snapshot: ServiceStatusSnapshot) -> String {
        let disrupted = snapshot.disruptedLines.count
        if disrupted == 1 { return string("serviceStatus.disruptedLine") }
        if disrupted > 1 { return string("serviceStatus.disruptedLines", disrupted) }
        let level = snapshot.headlineLevel
        return level == .goodService ? string("serviceStatus.allLinesGood") : levelLabel(level)
    }

    /// The lines other than the rider's in a line: how many are disrupted, that they run well, or that nothing runs
    public func otherLinesSummary(_ others: [LineStatus]) -> String {
        let disrupted = others.filter(\.level.isDisrupted).count
        if disrupted == 1 { return string("serviceStatus.disruptedLine") }
        if disrupted > 1 { return string("serviceStatus.disruptedLines", disrupted) }
        let level = others.overallLevel
        return level == .goodService ? string("serviceStatus.restGood") : levelLabel(level)
    }

    public func levelDescription(_ level: ServiceStatusLevel) -> String {
        string("serviceStatus.levelDescriptions.\(level.rawValue)")
    }

    /// What is wrong on the line in words, worst first ("Part suspended, Minor delays"), or its level alone
    /// (`lineLevels`). Cancelled trains go by that name: the server has no level for them, and files a lone one under
    /// severe delays.
    public func lineLevels(_ status: LineStatus) -> String {
        var labels: [String] = []
        for disruption in status.headlineDisruptions {
            let isCancellation = disruption.kind == .cancellations || disruption.isPartlyCancelled
            let label = isCancellation ? disruptionTitle(disruption) : levelLabel(disruption.level)
            if !labels.contains(label) { labels.append(label) }
        }
        return labels.isEmpty ? levelLabel(status.level) : labels.joined(separator: ", ")
    }

    /// The station card's headline word: "Good service", "Delays", "Planned works"…
    public func kindLabel(_ kind: StationStatusKind) -> String { string("serviceStatus.station.kinds.\(kind.rawValue)") }

    /// The timetable's name: "Sun–Thu", "Fri–Sat", "Night"
    public func dayTypeLabel(_ dayType: DayType) -> String { string("serviceStatus.dayType.\(dayType.rawValue)") }

    // MARK: Disruptions

    /// "Delayed trains", "No service"…; the level's own label for a kind this build doesn't know (`disruptionTitle`)
    public func disruptionTitle(_ disruption: Disruption) -> String {
        if disruption.isPartlyCancelled { return string("serviceStatus.partlyCancelled.title") }
        return disruption.kind == .other
            ? levelLabel(disruption.level) : string("serviceStatus.disruptions.\(disruption.kind.rawValue)")
    }

    /// One sentence on what the disruption means for the line, when there is a stretch to name (`disruptionSummary`)
    public func disruptionSummary(_ disruption: Disruption) -> String? {
        // A partly cancelled train tells of itself: other trains still call at the stations it leaves out
        guard let section = disruption.section, !disruption.isPartlyCancelled else { return nil }
        let (from, to) = (stationName(section.fromStationId), stationName(section.toStationId))
        switch disruption.kind {
        case .skippedStops:
            return string("serviceStatus.notStoppingAt", section.stationIds.map(stationName).joined(separator: ", "))
        case .suspension, .curtailment, .cancellations:
            return string("serviceStatus.noServiceBetween", from, to)
        case .delays, .extraTrains, .other:
            return string("serviceStatus.affectedStretch", from, to)
        }
    }

    /// Why the disruption is happening, when the announcement said (`disruptionReason`)
    public func disruptionReason(_ disruption: Disruption) -> String? {
        guard let reason = disruption.reason?.localized(in: language), !reason.isEmpty else { return nil }
        return reason
    }

    /// "Until Sun, 23 Aug 04:00" for an announced disruption with an end; nothing when open-ended (`disruptionUntil`)
    public func disruptionUntil(_ disruption: Disruption) -> String? {
        guard let to = disruption.validity?.to, let date = IsraelTime.date(fromAPI: to) else { return nil }
        return string("serviceStatus.until", LocalizedDate.shortDayTime(date, language: language))
    }

    /// "Shuttle buses · free of charge": the kind of alternative, and whether it costs anything (`alternativeLabel`)
    public func alternativeLabel(_ alternative: TravelAlternative) -> String {
        let mode = string("serviceStatus.modes.\(alternative.mode.rawValue)")
        return alternative.free ? "\(mode) · \(string("serviceStatus.free"))" : mode
    }

    /// What Israel Railways says about the alternative, in the rider's language or the closest there is
    public func alternativeDescription(_ alternative: TravelAlternative) -> String {
        alternative.description.localized(in: language)
    }

    // MARK: Trains

    /// "HH:mm" of a wall-clock time from the timetable ("2026-09-10T08:30:00") (`clockTime`)
    public static func clockTime(_ wallClock: String) -> String {
        guard let date = IsraelTime.date(fromAPI: wallClock) else {
            return String(wallClock.dropFirst(11).prefix(5))
        }
        let parts = IsraelTime.calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// The one-line consequence for a train: late by, cancelled, terminates early, skips stops (`trainConsequence`)
    public func trainConsequence(_ train: AffectedTrain) -> String {
        switch train.status {
        case .cancelled:
            string("serviceStatus.cancelled")
        case .curtailed:
            string(
                "serviceStatus.terminatesAt", stationName(train.actualDestinationStationId ?? train.destinationStationId))
        case .skippingStops:
            string(
                "serviceStatus.skipsStations", (train.skippedStationIds ?? []).map(stationName).joined(separator: ", "))
        case .added:
            string("serviceStatus.addedTrain", Self.clockTime(train.departureTime))
        case .delayed, .other:
            string("serviceStatus.minutesLate", train.delayMinutes)
        }
    }

    /// Everything there is to say of a train on its disruption's card, a line each. A partly cancelled train has when
    /// it leaves, where it doesn't run, and the train that runs there instead; any other just its consequence. Either
    /// says how late the train is, as it isn't listed again among the delays.
    public func trainDetails(_ train: AffectedTrain, of disruption: Disruption) -> [String] {
        let isLateToo =
            [.curtailed, .skippingStops].contains(train.status) && train.delayMinutes >= ServiceStatusLevel.minorDelayMinutes
        let late = isLateToo ? string("serviceStatus.minutesLate", train.delayMinutes) : nil
        guard disruption.isPartlyCancelled else { return [trainConsequence(train), late].compactMap(\.self) }
        let departs = string(
            "serviceStatus.partlyCancelled.departs", stationName(train.actualOriginStationId ?? train.originStationId),
            Self.clockTime(train.actualDepartureTime ?? train.departureTime))
        var details = [[departs, late].compactMap(\.self).joined(separator: " · ")]
        if let stretch = train.notRunning {
            details.append(
                string(
                    "serviceStatus.partlyCancelled.notRunning", stationName(stretch.fromStationId),
                    stationName(stretch.toStationId)))
        } else {
            details.append(trainConsequence(train))
        }
        if let replacement = train.replacement {
            details.append(
                string(
                    "serviceStatus.partlyCancelled.replacement", replacement.trainNumber,
                    stationName(replacement.originStationId), Self.clockTime(replacement.departureTime)))
        }
        return details
    }

    /// What a disruption means at a stop on the line's strip: the trains that miss it, or how the line runs there
    public func stopNote(_ stop: LineStop) -> String? {
        guard stop.missedBy.isEmpty else {
            return string("serviceStatus.partlyCancelled.notStoppingHere", stop.missedBy.map(String.init).joined(separator: ", "))
        }
        return stop.level.map(levelLabel)
    }

    // MARK: Station hours

    /// The short name of a day of the week, 1 = Sunday: "Sun", "יום א׳" (the `dayName` of `use-station-card-status.ts`)
    public func dayName(_ day: Int) -> String { LocalizedDate.shortWeekday(day: day, language: language) }

    /// The days a row of hours applies to: "Sun–Thu", "Fri"
    public func dayRangeLabel(_ hours: StationHours) -> String { hours.dayRangeLabel(dayName: dayName) }

    /// "05:00–22:30" (kept left-to-right in a right-to-left sentence), "24 hours", or "Closed", with the page's note
    /// (`hoursLabel`)
    public func hoursLabel(_ hours: StationHours) -> String {
        let label =
            if hours.allDay {
                string("serviceStatus.station.allDay")
            } else if hours.closed {
                string("serviceStatus.station.closed")
            } else {
                "\u{2066}\(hours.opens ?? "")–\(hours.closes ?? "")\u{2069}"
            }
        guard let note = hours.note, !note.isEmpty else { return label }
        return "\(label) · \(note)"
    }

    /// "Entrance", "Ticket office", "Customer service"; nil for a kind this build doesn't know
    public func hoursKindLabel(_ kind: StationHoursKind) -> String? {
        switch kind {
        case .entrance: string("serviceStatus.station.entranceHours")
        case .ticketOffice: string("serviceStatus.station.ticketOffice")
        case .customerService: string("serviceStatus.station.customerService")
        case .other: nil
        }
    }

    /// When an open state changes next: "until 22:30" while open, "opens 05:00" (today) or "opens Sun 05:00" while
    /// closed; nothing when there is no time to name (`openStateDetail`).
    /// - Parameter today: the day of the week now, 1 = Sunday (`WallClock.day`)
    public func openStateDetail(_ state: OpenState, today: Int) -> String? {
        switch state {
        case .open(let until):
            return until.map { string("serviceStatus.station.until", $0) }
        case .closed(let opensAt):
            guard let opensAt else { return nil }
            return opensAt.day == today
                ? string("serviceStatus.station.opensAt", opensAt.time)
                : string("serviceStatus.station.opensOn", dayName(opensAt.day), opensAt.time)
        case .unknown:
            return nil
        }
    }

    /// "Open until 22:30", "Closing soon", "Closed · opens 05:00", or the badge's word alone; nil when there are no
    /// hours to go by (`openBadgeText`)
    public func openBadgeText(_ state: OpenState, at clock: WallClock) -> String? {
        guard let badge = state.badge(at: clock) else { return nil }
        let detail = openStateDetail(state, today: clock.day)
        switch badge {
        case .open:
            return detail.map { "\(string("serviceStatus.station.open")) \($0)" } ?? string("serviceStatus.station.openNow")
        case .closingSoon:
            return string("serviceStatus.station.closingSoon")
        case .closed:
            let word = string("serviceStatus.station.closedNow")
            return detail.map { "\(word) · \($0)" } ?? word
        }
    }
}

import BetterRailKit
import BetterRailUI
import SwiftUI

// The Service Status screens' colours (`service-status-theme.ts`) and words (`service-status-text.ts`).

extension DynamicColor {
    /// A "#RRGGBB" colour from the line catalogue, the same in light and dark
    static func hex(_ hex: String) -> DynamicColor {
        DynamicColor(.argb(0xFF00_0000 | (UInt32(hex.dropFirst(), radix: 16) ?? 0x8E8E93)))
    }
}

/// Status colours. The fills are for dots, bands and tints; text in a level's colour takes its ink, darkened in light
/// mode until small text reads at 4.5:1.
enum StatusColors {
    private static func pair(_ light: UInt32, _ dark: UInt32) -> DynamicColor {
        DynamicColor(light: .argb(0xFF00_0000 | light), dark: .argb(0xFF00_0000 | dark))
    }

    /// `STATUS_LEVEL_COLORS`
    static func fill(_ level: ServiceStatusLevel) -> DynamicColor {
        switch level {
        case .goodService: pair(0x2E9E4F, 0x4CD964)
        case .minorDelays: pair(0xD48A00, 0xFFB020)
        case .severeDelays: pair(0xD93A2F, 0xFF5A4F)
        case .partSuspended: pair(0xC2185B, 0xFF6B9A)
        case .suspended: pair(0x7B1FA2, 0xC77DFF)
        case .noService, .unknown: pair(0x8E8E93, 0x98989F)
        }
    }

    /// `STATUS_LEVEL_INKS`
    static func ink(_ level: ServiceStatusLevel) -> DynamicColor {
        switch level {
        case .goodService: pair(0x1B7F3A, 0x4CD964)
        case .minorDelays: pair(0x9C6300, 0xFFB020)
        case .severeDelays: pair(0xC8362B, 0xFF5A4F)
        case .partSuspended, .suspended: fill(level)
        case .noService, .unknown: pair(0x6E6E73, 0x98989F)
        }
    }

    private static let planned = pair(0x3F51B5, 0x8C9EFF)

    /// `STATION_KIND_COLORS`; nil (waiting on the station's trains) is grey
    static func fill(_ kind: StationStatusKind?) -> DynamicColor {
        switch kind {
        case .good: fill(.goodService)
        case .delays: fill(.minorDelays)
        case .cancellations: fill(.severeDelays)
        case .planned: planned
        case .noService, .closed, .unknown, nil: fill(.unknown)
        }
    }

    /// `STATION_KIND_INKS`
    static func ink(_ kind: StationStatusKind?) -> DynamicColor {
        switch kind {
        case .good: ink(.goodService)
        case .delays: ink(.minorDelays)
        case .cancellations: ink(.severeDelays)
        case .planned: planned
        case .noService, .closed, .unknown, nil: ink(.unknown)
        }
    }

    /// Text that reads on a line's colour (`contrastText`)
    static func contrastText(_ hex: String) -> Color {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return luminance > 0.6 ? Color(red: 0x1D / 255, green: 0x1D / 255, blue: 0x1F / 255) : .white
    }
}

extension View {
    /// A colour as a translucent wash behind text in that colour (`tinted`)
    func tinted(_ color: DynamicColor, opacity: Double = 0.16) -> some View {
        background(color.color.opacity(opacity))
    }
}

/// The Service Status screens' words, in the app's language (`service-status-text.ts`)
enum StatusText {
    static var language: AppLanguage { Localized.language ?? .english }

    /// The station's name in the app's language, or its id for a station the app doesn't know (`stationName`)
    static func stationName(_ id: String) -> String {
        (try? Stations.bundled.get())?[id]?.name(in: language) ?? id
    }

    /// The line's name, falling back to what the server sent (`lineName`)
    static func lineName(_ status: LineStatus) -> String {
        RailLines.bundled[status.lineId]?.name[language]
            ?? (language == .hebrew ? status.line.name.he : status.line.name.en)
    }

    static func levelLabel(_ level: ServiceStatusLevel) -> String {
        Localized.string("serviceStatus.levels.\(level.rawValue)")
    }

    static func levelDescription(_ level: ServiceStatusLevel) -> String {
        Localized.string("serviceStatus.levelDescriptions.\(level.rawValue)")
    }

    /// What's wrong on the line, worst first ("Part suspended, Minor delays"), or its level alone (`lineLevels`)
    static func lineLevels(_ status: LineStatus) -> String {
        // Extra trains are a good-service card; they aren't what's wrong with the line
        var levels: [ServiceStatusLevel] = []
        for level in status.disruptions.map(\.level) where level != .goodService && !levels.contains(level) {
            levels.append(level)
        }
        return (levels.isEmpty ? [status.level] : levels).map(levelLabel).joined(separator: ", ")
    }

    static func disruptionTitle(_ disruption: Disruption) -> String {
        Localized.string("serviceStatus.disruptions.\(disruption.kind.rawValue)")
    }

    /// What the disruption means for the line, when there's a stretch to name (`disruptionSummary`)
    static func disruptionSummary(_ disruption: Disruption) -> String? {
        guard let section = disruption.section else { return nil }
        let from = stationName(section.fromStationId)
        let to = stationName(section.toStationId)
        switch disruption.kind {
        case .skippedStops:
            return Localized.string(
                "serviceStatus.notStoppingAt", section.stationIds.map(stationName).joined(separator: ", "))
        case .suspension, .curtailment, .cancellations:
            return Localized.string("serviceStatus.noServiceBetween", from, to)
        default:
            return Localized.string("serviceStatus.affectedStretch", from, to)
        }
    }

    /// "HH:mm" of a naive wall-clock time from the timetable (`clockTime`)
    static func clockTime(_ naive: String) -> String {
        guard let date = IsraelTime.date(fromAPI: naive) else { return String(naive.dropFirst(11).prefix(5)) }
        return format(date, "HH:mm")
    }

    /// The one-line consequence for a train (`trainConsequence`)
    static func trainConsequence(_ train: AffectedTrain) -> String {
        switch train.status {
        case .cancelled: Localized.string("serviceStatus.cancelled")
        case .curtailed:
            Localized.string(
                "serviceStatus.terminatesAt", stationName(train.actualDestinationStationId ?? train.destinationStationId))
        case .skippingStops:
            Localized.string(
                "serviceStatus.skipsStations", (train.skippedStationIds ?? []).map(stationName).joined(separator: ", "))
        case .added: Localized.string("serviceStatus.addedTrain", clockTime(train.departureTime))
        case .delayed: Localized.string("serviceStatus.minutesLate", train.delayMinutes)
        }
    }

    static func localizedText(_ text: LocalizedText) -> String { text.text(in: language) }

    /// "Shuttle buses · free of charge" (`alternativeLabel`)
    static func alternativeLabel(_ alternative: TravelAlternative) -> String {
        let mode = Localized.string("serviceStatus.modes.\(alternative.mode.rawValue)")
        return alternative.free ? "\(mode) · \(Localized.string("serviceStatus.free"))" : mode
    }

    /// "Until Sun, 23 Aug 04:00" for an announced disruption with an end (`disruptionUntil`)
    static func disruptionUntil(_ disruption: Disruption) -> String? {
        guard let to = disruption.validity?.to, let date = IsraelTime.date(fromAPI: to) else { return nil }
        return Localized.string("serviceStatus.until", format(date, "EEE, d MMM HH:mm"))
    }

    /// When an open state changes next: "until 22:30", "opens 05:00" today or "opens Sun 05:00" (`openStateDetail`)
    static func openStateDetail(_ state: OpenState, today: Int) -> String? {
        switch state {
        case .open(let until?): Localized.string("serviceStatus.station.until", until)
        case .closed(let opening?):
            opening.day == today
                ? Localized.string("serviceStatus.station.opensAt", opening.time)
                : Localized.string("serviceStatus.station.opensOn", dayName(opening.day), opening.time)
        default: nil
        }
    }

    /// A day's short name (1 = Sunday) in the app's language
    static func dayName(_ day: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = Localized.locale
        let names = formatter.shortWeekdaySymbols ?? []
        return names.indices.contains(day - 1) ? names[day - 1] : ""
    }

    /// `date` on Israel's clock, in the app's language
    static func format(_ date: Date, _ template: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Localized.locale
        formatter.timeZone = IsraelTime.timeZone
        formatter.dateFormat = template
        return formatter.string(from: date)
    }

    /// The day type's short name: "Sun–Thu", "Fri–Sat", "Night"
    static func dayTypeLabel(_ dayType: DayType) -> String {
        Localized.string("serviceStatus.dayType.\(dayType.rawValue)")
    }
}

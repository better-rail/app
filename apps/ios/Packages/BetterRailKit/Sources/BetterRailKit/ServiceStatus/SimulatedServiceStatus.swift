import Foundation

/// A made-up status snapshot for working on the status screens while no trains run (the small hours, Shabbat)
/// (`simulated-service-status.ts`). Every level and every kind of disruption is in it, on the catalogue's lines, with
/// sections the map can draw. Debug builds serve it with `-SimulateServiceStatus YES`.
public enum SimulatedServiceStatus {
    private static func localized(_ he: String, _ en: String, _ ru: String, _ ar: String) -> LocalizedText {
        LocalizedText(he: he, en: en, ru: ru, ar: ar)
    }

    /// A naive wall-clock ISO string on Israel's clock, as the timetable gives them, some minutes from now
    static func at(_ now: Date, _ minutesFromNow: Int) -> String {
        naive(now.addingTimeInterval(TimeInterval(minutesFromNow * 60)))
    }

    static func naive(_ date: Date) -> String {
        let c = IsraelTime.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0,
            c.second ?? 0)
    }

    static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private struct TrainSpec {
        var number: Int
        var status: AffectedTrainStatus
        /// Minutes from now the train left its origin (negative: already on its way)
        var departed: Int
        /// Minutes the whole run takes
        var duration: Int
        var delay = 0
        /// Runs from the line's last station to its first
        var back = false
        var actualDestinationStationId: String?
        var skippedStationIds: [String]?
    }

    /// A train along the whole of `line`, one way or the other
    private static func train(_ now: Date, _ line: RailLine, _ spec: TrainSpec) -> AffectedTrain {
        let ends = [line.stationIds.first ?? "", line.stationIds.last ?? ""]
        let (origin, destination) = spec.back ? (ends[1], ends[0]) : (ends[0], ends[1])
        return AffectedTrain(
            trainNumber: spec.number, status: spec.status, originStationId: origin, destinationStationId: destination,
            departureTime: at(now, spec.departed), arrivalTime: at(now, spec.departed + spec.duration),
            delayMinutes: spec.delay, actualDestinationStationId: spec.actualDestinationStationId,
            skippedStationIds: spec.skippedStationIds)
    }

    /// The stretch of `line` between two of its stations, inclusive, in the line's order
    private static func section(_ line: RailLine, _ from: String, _ to: String) -> DisruptionSection {
        let a = line.stationIds.firstIndex(of: from) ?? 0
        let b = line.stationIds.firstIndex(of: to) ?? 0
        return DisruptionSection(
            fromStationId: from, toStationId: to, stationIds: Array(line.stationIds[min(a, b)...max(a, b)]))
    }

    private static func disruption(
        _ kind: DisruptionKind, _ level: ServiceStatusLevel, _ section: DisruptionSection?, _ trains: [AffectedTrain]
    ) -> Disruption {
        Disruption(
            id: section.map { "\(kind.rawValue):\($0.fromStationId)-\($0.toStationId)" } ?? kind.rawValue, kind: kind,
            level: level, section: section, trains: trains, source: .realtime)
    }

    /// Works announced by Israel Railways: no trains on a stretch this weekend, why, free shuttles and reinforced
    /// buses instead, and a page about it
    private static func announcedWorks(
        _ now: Date, _ line: RailLine, _ from: String, _ to: String, _ trains: [AffectedTrain]
    ) -> Disruption {
        let section = section(line, from, to)
        return Disruption(
            id: "announcement:\(section.fromStationId)-\(section.toStationId)", kind: .suspension,
            level: .partSuspended, section: section, trains: trains, source: .announcement,
            reason: localized(
                "עבודות תשתית מצילות חיים באזור זבולון", "Life-saving infrastructure works near Zevulun",
                "Работы по обновлению инфраструктуры в районе Звулун", "أعمال بنية تحتية منقذة للحياة في منطقة زفولون"),
            alternatives: [
                TravelAlternative(
                    mode: .shuttle, free: true,
                    description: localized(
                        "היסעים בין חיפה מרכז השמונה לתחנות הצפון",
                        "Shuttles between Haifa Center HaShmona and the northern stations",
                        "Шаттлы между Хайфа Мерказ ха-Шмона и северными станциями",
                        "حافلات بديلة بين حيفا المركز هشمونا ومحطات الشمال")),
                TravelAlternative(
                    mode: .bus, free: false,
                    description: localized(
                        "קווי אוטובוס מוגברים מחיפה לכיוון נהריה", "Reinforced bus lines from Haifa towards Nahariya",
                        "Усиленные автобусные маршруты из Хайфы в сторону Нагарии",
                        "خطوط حافلات معزّزة من حيفا باتجاه نهاريا")),
            ],
            link: "https://www.rail.co.il/?page=north-200826",
            validity: DisruptionValidity(from: at(now, -12 * 60), to: at(now, 2 * 24 * 60)))
    }

    private static func echo(_ line: RailLine) -> LineCatalogueEcho {
        LineCatalogueEcho(
            badge: line.badge, color: line.color, name: .init(he: line.name.he, en: line.name.en),
            stationIds: line.stationIds)
    }

    private static func sortedWorstFirst(_ disruptions: [Disruption]) -> [Disruption] {
        disruptions.enumerated().sorted { a, b in
            let order = b.element.level.compare(a.element.level)
            return order != 0 ? order < 0 : a.offset < b.offset
        }.map(\.element)
    }

    /// A line with something wrong: its level is its worst disruption's, its counts follow the trains
    private static func disrupted(_ line: RailLine, _ active: Int, _ disruptions: [Disruption]) -> LineStatus {
        let sorted = sortedWorstFirst(disruptions)
        let trains = disruptions.flatMap(\.trains)
        return LineStatus(
            lineId: line.id, level: sorted.first?.level ?? .goodService, disruptions: sorted,
            trains: LineTrainCounts(
                active: active, delayed: trains.filter { $0.status == .delayed }.count,
                cancelled: trains.filter { $0.status == .cancelled }.count,
                maxDelayMinutes: max(0, trains.map(\.delayMinutes).max() ?? 0)),
            line: echo(line))
    }

    /// A line with nothing wrong, or nothing running
    private static func quiet(_ line: RailLine, _ level: ServiceStatusLevel, _ active: Int) -> LineStatus {
        LineStatus(
            lineId: line.id, level: level, disruptions: [],
            trains: LineTrainCounts(active: active, delayed: 0, cancelled: 0, maxDelayMinutes: 0), line: echo(line))
    }

    public static func snapshot(now: Date = .now, lines catalogue: RailLines = .bundled) -> ServiceStatusSnapshot {
        func line(_ id: String) -> RailLine {
            catalogue[id]
                ?? RailLine(
                    id: id, badge: id, color: "#8E8E93", textColor: "#FFFFFF", badgeStyle: .solid,
                    name: .init(he: id, en: id, ar: id, ru: id), stationIds: [])
        }
        let l1 = line("1")
        let l2 = line("2")
        let l3 = line("3")
        let l5 = line("5")
        let l6 = line("6")
        let l7 = line("7")

        var skipped = disruption(
            .skippedStops, .minorDelays, section(l7, "8600", "8600"),
            [
                train(
                    now, l7,
                    TrainSpec(
                        number: 711, status: .skippingStops, departed: -35, duration: 60, skippedStationIds: ["8600"])),
                train(
                    now, l7,
                    TrainSpec(
                        number: 714, status: .skippingStops, departed: -20, duration: 60, back: true,
                        skippedStationIds: ["8600"])),
            ])
        skipped.source = .announcement
        skipped.reason = localized(
            "עבודות בתחנת נתב\"ג", "Works at Ben Gurion Airport station", "Работы на станции Бен-Гурион",
            "أعمال في محطة مطار بن غوريون")
        skipped.validity = DisruptionValidity(from: at(now, -3 * 60), to: nil)
        // And two extra trains Israel Railways put on for an event, unknown to the schedule
        var extra = disruption(
            .extraTrains, .goodService, nil,
            [
                train(now, l7, TrainSpec(number: 9704, status: .added, departed: 25, duration: 60)),
                train(now, l7, TrainSpec(number: 9706, status: .added, departed: 55, duration: 60)),
            ])
        extra.source = .timetable

        let lines: [LineStatus] = [
            // Nahariya – Modi'in: announced works have the trains ending at Haifa, and a few are running late
            disrupted(
                l1, 9,
                [
                    announcedWorks(
                        now, l1, "1600", "2100",
                        [
                            train(
                                now, l1,
                                TrainSpec(
                                    number: 139, status: .curtailed, departed: -70, duration: 150, back: true,
                                    actualDestinationStationId: "2100"))
                        ]),
                    disruption(
                        .delays, .minorDelays, nil,
                        [
                            train(now, l1, TrainSpec(number: 141, status: .delayed, departed: -55, duration: 150, delay: 9)),
                            train(
                                now, l1,
                                TrainSpec(number: 144, status: .delayed, departed: -40, duration: 150, delay: 7, back: true)),
                            train(now, l1, TrainSpec(number: 145, status: .delayed, departed: -25, duration: 150, delay: 6)),
                        ]),
                ]),
            // Binyamina – Ashkelon: trains end at Ashdod, nothing on to Ashkelon, and a couple are late
            disrupted(
                l2, 7,
                [
                    disruption(
                        .curtailment, .partSuspended, section(l2, "5800", "5900"),
                        [
                            train(
                                now, l2,
                                TrainSpec(
                                    number: 221, status: .curtailed, departed: -70, duration: 130,
                                    actualDestinationStationId: "5800")),
                            train(
                                now, l2,
                                TrainSpec(
                                    number: 223, status: .curtailed, departed: -40, duration: 130,
                                    actualDestinationStationId: "5800")),
                        ]),
                    disruption(
                        .delays, .minorDelays, nil,
                        [
                            train(
                                now, l2,
                                TrainSpec(number: 224, status: .delayed, departed: -35, duration: 130, delay: 8, back: true)),
                            train(
                                now, l2,
                                TrainSpec(number: 226, status: .delayed, departed: -5, duration: 130, delay: 6, back: true)),
                        ]),
                ]),
            // Nahariya – Be'er Sheva: badly late all along
            disrupted(
                l3, 8,
                [
                    disruption(
                        .delays, .severeDelays, nil,
                        [
                            train(now, l3, TrainSpec(number: 311, status: .delayed, departed: -95, duration: 180, delay: 22)),
                            train(
                                now, l3,
                                TrainSpec(number: 314, status: .delayed, departed: -80, duration: 180, delay: 17, back: true)),
                            train(now, l3, TrainSpec(number: 313, status: .delayed, departed: -50, duration: 180, delay: 11)),
                            train(
                                now, l3,
                                TrainSpec(number: 316, status: .delayed, departed: -20, duration: 180, delay: 6, back: true)),
                        ])
                ]),
            quiet(line("3X"), .goodService, 2),
            quiet(line("4"), .goodService, 4),
            // Netanya – Bet Shemesh: the trains past Lod are cancelled
            disrupted(
                l5, 5,
                [
                    disruption(
                        .cancellations, .partSuspended, section(l5, "5000", "6300"),
                        [
                            train(now, l5, TrainSpec(number: 511, status: .cancelled, departed: -30, duration: 95)),
                            train(now, l5, TrainSpec(number: 514, status: .cancelled, departed: -10, duration: 95, back: true)),
                        ])
                ]),
            quiet(line("25"), .goodService, 2),
            // Herzliya – Be'er Sheva: every train cancelled
            disrupted(
                l6, 3,
                [
                    disruption(
                        .suspension, .suspended, section(l6, "3500", "7320"),
                        [
                            train(now, l6, TrainSpec(number: 611, status: .cancelled, departed: -60, duration: 140)),
                            train(now, l6, TrainSpec(number: 612, status: .cancelled, departed: -45, duration: 140, back: true)),
                            train(now, l6, TrainSpec(number: 613, status: .cancelled, departed: -15, duration: 140)),
                        ])
                ]),
            // Herzliya – Jerusalem: running through the airport without stopping
            disrupted(l7, 6, [skipped, extra]),
            quiet(line("12"), .goodService, 1),
            quiet(line("9"), .goodService, 2),
            quiet(line("10"), .goodService, 2),
            quiet(line("11"), .noService, 0),
            quiet(line("8"), .noService, 0),
        ]

        var counts: [String: Int] = [:]
        for line in lines { counts[line.level.rawValue, default: 0] += 1 }
        let level = lines.map(\.level).filter(\.isDisrupted).reduce(ServiceStatusLevel.goodService) {
            $1.compare($0) > 0 ? $1 : $0
        }
        let generatedAt = iso(now)
        return ServiceStatusSnapshot(
            generatedAt: generatedAt, serviceDate: String(naive(now).prefix(10)),
            realtime: .init(available: true, updatedAt: generatedAt), announcements: .init(updatedAt: generatedAt),
            timetable: .init(checkedAt: generatedAt, available: true), network: .init(level: level, counts: counts),
            lines: lines)
    }

    /// A made-up departure board to go with the snapshot: on every line through the station, three trains each way
    /// over the next hour and a half, one running late, one cancelled, and the furthest off not yet seen live.
    public static func departures(stationId: String, now: Date = .now, lines catalogue: RailLines = .bundled)
        -> StationDepartures
    {
        let lines = catalogue.lines.filter { $0.stationIds.contains(stationId) }
        return StationDepartures(
            stationId: stationId, generatedAt: iso(now), realtime: .init(available: true),
            lines: lines.enumerated().map { lineIndex, line in
                let ends = [line.stationIds.first ?? "", line.stationIds.last ?? ""]
                return StationLineDepartures(
                    lineId: line.id,
                    directions: ends.filter { $0 != stationId }.enumerated().map { direction, towards in
                        StationDepartureDirection(
                            towardsStationId: towards,
                            trains: (0..<3).map { n in
                                StationDeparture(
                                    trainNumber: 400 + 100 * lineIndex + 2 * n + direction,
                                    time: at(now, 7 + 30 * n + 5 * lineIndex + 3 * direction),
                                    delayMinutes: n == 1 && direction == 0 ? 12 : n == 0 && lineIndex == 1 ? 4 : 0,
                                    platform: 1 + direction, destinationStationId: towards,
                                    cancelled: n == 2 && lineIndex == 1 && direction == 1, live: n < 2)
                            })
                    })
            })
    }
}

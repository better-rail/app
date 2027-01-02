package com.betterrail.data.status

import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter

// A made-up status snapshot for working on the status screens while no trains run (the small hours, Shabbat), as RN
// simulated-service-status.ts: every level and every kind of disruption, on the lines of the catalogue, with sections
// the map can draw. Served only in debug builds with `setprop debug.betterrail.simulatestatus 1`, and in the measurement builds with
// `debug.betterrail.perfstatus`.

private fun localized(he: String, en: String, ru: String, ar: String) = LocalizedText(he = he, en = en, ru = ru, ar = ar)

private val naive = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss")

/** A naive wall-clock ISO string, as the timetable gives them, some minutes from now. */
private fun at(now: LocalDateTime, minutesFromNow: Int): String = now.plusMinutes(minutesFromNow.toLong()).format(naive)

private class TrainSpec(
    val number: Int,
    val status: AffectedTrainStatus,
    /** Minutes from now the train left its origin (negative: already on its way) */
    val departed: Int,
    /** Minutes the whole run takes */
    val duration: Int,
    val delay: Int = 0,
    /** Runs from the line's last station to its first */
    val back: Boolean = false,
    val actualDestinationStationId: String? = null,
    val skippedStationIds: List<String>? = null,
)

private class Simulation(private val rail: RailLines, private val now: LocalDateTime) {
    fun catalogue(id: String): RailLine = rail.line(id) ?: error("No line $id in the catalogue")

    /** A train along the whole of [line], one way or the other. */
    fun train(line: RailLine, spec: TrainSpec): AffectedTrain {
        val ends = listOf(line.stationIds.first(), line.stationIds.last())
        val (origin, destination) = if (spec.back) ends[1] to ends[0] else ends[0] to ends[1]
        return AffectedTrain(
            trainNumber = spec.number,
            status = spec.status,
            originStationId = origin,
            destinationStationId = destination,
            departureTime = at(now, spec.departed),
            arrivalTime = at(now, spec.departed + spec.duration),
            delayMinutes = spec.delay,
            actualDestinationStationId = spec.actualDestinationStationId,
            skippedStationIds = spec.skippedStationIds,
        )
    }

    /**
     * A train that runs only part of [line]: one that sets out from [at] half an hour after it should have left its
     * origin, or one that ends there.
     */
    fun partial(line: RailLine, spec: TrainSpec, at: String, startsLate: Boolean): AffectedTrain {
        val whole = train(line, spec)
        return if (startsLate) {
            whole.copy(
                status = AffectedTrainStatus.SkippingStops,
                actualOriginStationId = at,
                actualDepartureTime = at(now, spec.departed + 30),
                notRunning = TrainStretch(whole.originStationId, at),
            )
        } else {
            whole.copy(
                status = AffectedTrainStatus.Curtailed,
                actualDestinationStationId = at,
                notRunning = TrainStretch(at, whole.destinationStationId),
            )
        }
    }

    /** The stretch of [line] between two of its stations, inclusive, in the line's order. */
    fun section(line: RailLine, from: String, to: String): DisruptionSection {
        val a = line.stationIds.indexOf(from)
        val b = line.stationIds.indexOf(to)
        require(a >= 0 && b >= 0) { "$from–$to is not on line ${line.id}" }
        return DisruptionSection(from, to, line.stationIds.subList(minOf(a, b), maxOf(a, b) + 1))
    }

    fun disruption(kind: DisruptionKind, level: ServiceStatusLevel, where: DisruptionSection?, trains: List<AffectedTrain>) = Disruption(
        id = if (where != null) "${kind.key}:${where.fromStationId}-${where.toStationId}" else kind.key,
        kind = kind,
        level = level,
        section = where,
        trains = trains,
        source = DisruptionSource.Realtime,
    )

    /** Works announced by Israel Railways: no trains on a stretch this weekend, why, shuttles and buses instead, a page about it. */
    fun announcedWorks(line: RailLine, from: String, to: String, trains: List<AffectedTrain>): Disruption {
        val where = section(line, from, to)
        return Disruption(
            id = "announcement:${where.fromStationId}-${where.toStationId}",
            kind = DisruptionKind.Suspension,
            level = ServiceStatusLevel.PartSuspended,
            section = where,
            trains = trains,
            source = DisruptionSource.Announcement,
            reason = localized(
                "עבודות תשתית מצילות חיים באזור זבולון",
                "Life-saving infrastructure works near Zevulun",
                "Работы по обновлению инфраструктуры в районе Звулун",
                "أعمال بنية تحتية منقذة للحياة في منطقة زفولون",
            ),
            alternatives = listOf(
                TravelAlternative(
                    TransportMode.Shuttle,
                    free = true,
                    description = localized(
                        "היסעים בין חיפה מרכז השמונה לתחנות הצפון",
                        "Shuttles between Haifa Center HaShmona and the northern stations",
                        "Шаттлы между Хайфа Мерказ ха-Шмона и северными станциями",
                        "حافلات بديلة بين حيفا المركز هشمونا ومحطات الشمال",
                    ),
                ),
                TravelAlternative(
                    TransportMode.Bus,
                    free = false,
                    description = localized(
                        "קווי אוטובוס מוגברים מחיפה לכיוון נהריה",
                        "Reinforced bus lines from Haifa towards Nahariya",
                        "Усиленные автобусные маршруты из Хайфы в сторону Нагарии",
                        "خطوط حافلات معزّزة من حيفا باتجاه نهاريا",
                    ),
                ),
            ),
            link = "https://www.rail.co.il/?page=north-200826",
            validity = DisruptionValidity(from = at(now, -12 * 60), to = at(now, 2 * 24 * 60)),
        )
    }

    private fun echo(line: RailLine) = LineEcho(line.id, line.color, LineEchoName(line.name.he, line.name.en), line.stationIds)

    /** A line with something wrong: its level is its worst disruption's, its counts follow the trains. */
    fun disrupted(line: RailLine, active: Int, disruptions: List<Disruption>): LineStatus {
        val sorted = disruptions.sortedByDescending { it.level.ordinal }
        val trains = disruptions.flatMap { it.trains }
        return LineStatus(
            lineId = line.id,
            level = sorted.firstOrNull()?.level ?: ServiceStatusLevel.GoodService,
            disruptions = sorted,
            trains = LineTrainCounts(
                active = active,
                delayed = trains.count { it.status == AffectedTrainStatus.Delayed },
                cancelled = trains.count { it.status == AffectedTrainStatus.Cancelled },
                maxDelayMinutes = maxOf(0, trains.maxOfOrNull { it.delayMinutes } ?: 0),
            ),
            line = echo(line),
        )
    }

    /** A line with nothing wrong, or nothing running. */
    fun quiet(line: RailLine, level: ServiceStatusLevel, active: Int) =
        LineStatus(line.id, level, emptyList(), LineTrainCounts(active = active), echo(line))
}

fun simulatedServiceStatus(rail: RailLines, now: LocalDateTime, zone: ZoneId = ZoneId.of("Asia/Jerusalem")): ServiceStatusSnapshot = with(Simulation(rail, now)) {
    val l1 = catalogue("1")
    val l2 = catalogue("2")
    val l3 = catalogue("3")
    val l5 = catalogue("5")
    val l6 = catalogue("6")
    val l7 = catalogue("7")
    val delayed = AffectedTrainStatus.Delayed

    val lines = listOf(
        // Nahariya – Modi'in: announced works have the trains ending at Haifa, and a few are running late
        disrupted(
            l1, 9,
            listOf(
                announcedWorks(l1, "1600", "2100", listOf(train(l1, TrainSpec(139, AffectedTrainStatus.Curtailed, -70, 150, actualDestinationStationId = "2100", back = true)))),
                disruption(
                    DisruptionKind.Delays, ServiceStatusLevel.MinorDelays, null,
                    listOf(
                        train(l1, TrainSpec(141, delayed, -55, 150, delay = 9)),
                        train(l1, TrainSpec(144, delayed, -40, 150, delay = 7, back = true)),
                        train(l1, TrainSpec(145, delayed, -25, 150, delay = 6)),
                    ),
                ),
            ),
        ),
        // Binyamina – Ashkelon: trains end at Ashdod, nothing on to Ashkelon, and a couple are late
        disrupted(
            l2, 7,
            listOf(
                disruption(
                    DisruptionKind.Curtailment, ServiceStatusLevel.PartSuspended, section(l2, "5800", "5900"),
                    listOf(
                        train(l2, TrainSpec(221, AffectedTrainStatus.Curtailed, -70, 130, actualDestinationStationId = "5800")),
                        train(l2, TrainSpec(223, AffectedTrainStatus.Curtailed, -40, 130, actualDestinationStationId = "5800")),
                    ),
                ),
                disruption(
                    DisruptionKind.Delays, ServiceStatusLevel.MinorDelays, null,
                    listOf(
                        train(l2, TrainSpec(224, delayed, -35, 130, delay = 8, back = true)),
                        train(l2, TrainSpec(226, delayed, -5, 130, delay = 6, back = true)),
                    ),
                ),
            ),
        ),
        // Nahariya – Be'er Sheva: badly late all along
        disrupted(
            l3, 8,
            listOf(
                disruption(
                    DisruptionKind.Delays, ServiceStatusLevel.SevereDelays, null,
                    listOf(
                        train(l3, TrainSpec(311, delayed, -95, 180, delay = 22)),
                        train(l3, TrainSpec(314, delayed, -80, 180, delay = 17, back = true)),
                        train(l3, TrainSpec(313, delayed, -50, 180, delay = 11)),
                        train(l3, TrainSpec(316, delayed, -20, 180, delay = 6, back = true)),
                    ),
                ),
            ),
        ),
        // Karmiel – Be'er Sheva on a day of protests: trains that leave out the north of the line, and around them
        // cancelled and late ones, more than the page lists at once
        catalogue("3X").let { l3x ->
            disrupted(
                l3x, 9,
                listOf(
                    Disruption(
                        id = "partlyCancelled",
                        kind = DisruptionKind.SkippedStops,
                        level = ServiceStatusLevel.PartSuspended,
                        partlyCancelled = true,
                        source = DisruptionSource.Realtime,
                        trains = listOf(
                            partial(l3x, TrainSpec(331, AffectedTrainStatus.SkippingStops, -20, 200, delay = 8), "2300", startsLate = true),
                            partial(l3x, TrainSpec(332, AffectedTrainStatus.Curtailed, -90, 200, back = true), "2100", startsLate = false),
                            partial(l3x, TrainSpec(335, AffectedTrainStatus.SkippingStops, 40, 200), "2100", startsLate = true),
                            partial(l3x, TrainSpec(336, AffectedTrainStatus.Curtailed, 10, 200, delay = 16, back = true), "2300", startsLate = false),
                        ),
                    ),
                    disruption(
                        DisruptionKind.Cancellations, ServiceStatusLevel.SevereDelays, null,
                        listOf(
                            train(l3x, TrainSpec(333, AffectedTrainStatus.Cancelled, 15, 200)),
                            train(l3x, TrainSpec(338, AffectedTrainStatus.Cancelled, 70, 200, back = true)),
                        ),
                    ),
                    disruption(
                        DisruptionKind.Delays, ServiceStatusLevel.SevereDelays, null,
                        listOf(
                            train(l3x, TrainSpec(329, AffectedTrainStatus.Delayed, -50, 200, delay = 19)),
                            train(l3x, TrainSpec(334, AffectedTrainStatus.Delayed, -5, 200, delay = 9, back = true)),
                            train(l3x, TrainSpec(337, AffectedTrainStatus.Delayed, 100, 200, delay = 7)),
                            train(l3x, TrainSpec(340, AffectedTrainStatus.Delayed, 130, 200, delay = 12, back = true)),
                            train(l3x, TrainSpec(341, AffectedTrainStatus.Delayed, 160, 200, delay = 7)),
                            train(l3x, TrainSpec(342, AffectedTrainStatus.Delayed, 190, 200, delay = 10, back = true)),
                        ),
                    ),
                ),
            )
        },
        quiet(catalogue("4"), ServiceStatusLevel.GoodService, 4),
        // Netanya – Bet Shemesh: the trains past Lod are cancelled
        disrupted(
            l5, 5,
            listOf(
                disruption(
                    DisruptionKind.Cancellations, ServiceStatusLevel.PartSuspended, section(l5, "5000", "6300"),
                    listOf(
                        train(l5, TrainSpec(511, AffectedTrainStatus.Cancelled, -30, 95)),
                        train(l5, TrainSpec(514, AffectedTrainStatus.Cancelled, -10, 95, back = true)),
                    ),
                ),
            ),
        ),
        quiet(catalogue("25"), ServiceStatusLevel.GoodService, 2),
        // Herzliya – Be'er Sheva: every train cancelled
        disrupted(
            l6, 3,
            listOf(
                disruption(
                    DisruptionKind.Suspension, ServiceStatusLevel.Suspended, section(l6, "3500", "7320"),
                    listOf(
                        train(l6, TrainSpec(611, AffectedTrainStatus.Cancelled, -60, 140)),
                        train(l6, TrainSpec(612, AffectedTrainStatus.Cancelled, -45, 140, back = true)),
                        train(l6, TrainSpec(613, AffectedTrainStatus.Cancelled, -15, 140)),
                    ),
                ),
            ),
        ),
        // Herzliya – Jerusalem: running through the airport without stopping, and two extra trains for an event
        disrupted(
            l7, 6,
            listOf(
                disruption(
                    DisruptionKind.SkippedStops, ServiceStatusLevel.MinorDelays, section(l7, "8600", "8600"),
                    listOf(
                        train(l7, TrainSpec(711, AffectedTrainStatus.SkippingStops, -35, 60, skippedStationIds = listOf("8600"))),
                        train(l7, TrainSpec(714, AffectedTrainStatus.SkippingStops, -20, 60, back = true, skippedStationIds = listOf("8600"))),
                    ),
                ).copy(
                    source = DisruptionSource.Announcement,
                    reason = localized("עבודות בתחנת נתב\"ג", "Works at Ben Gurion Airport station", "Работы на станции Бен-Гурион", "أعمال في محطة مطار بن غوريون"),
                    validity = DisruptionValidity(from = at(now, -3 * 60), to = null),
                ),
                disruption(
                    DisruptionKind.ExtraTrains, ServiceStatusLevel.GoodService, null,
                    listOf(
                        train(l7, TrainSpec(9704, AffectedTrainStatus.Added, 25, 60)),
                        train(l7, TrainSpec(9706, AffectedTrainStatus.Added, 55, 60)),
                    ),
                ).copy(source = DisruptionSource.Timetable),
            ),
        ),
        quiet(catalogue("12"), ServiceStatusLevel.GoodService, 1),
        quiet(catalogue("9"), ServiceStatusLevel.GoodService, 2),
        quiet(catalogue("10"), ServiceStatusLevel.GoodService, 2),
        quiet(catalogue("11"), ServiceStatusLevel.NoService, 0),
        quiet(catalogue("8"), ServiceStatusLevel.NoService, 0),
    )

    val counts = lines.groupingBy { it.level.key }.eachCount()
    val level = lines.map { it.level }.filter { it.isDisrupted }.maxByOrNull { it.ordinal } ?: ServiceStatusLevel.GoodService
    val generatedAt = now.atZone(zone).toInstant().toString()
    ServiceStatusSnapshot(
        schemaVersion = 1,
        generatedAt = generatedAt,
        serviceDate = now.toLocalDate().toString(),
        realtime = RealtimeState(available = true, updatedAt = generatedAt),
        announcements = AnnouncementsState(updatedAt = generatedAt),
        timetable = TimetableState(checkedAt = generatedAt, available = true),
        network = NetworkStatus(level, counts),
        lines = lines,
        updates = simulatedUpdates(now),
    )
}

/** Made-up announcements: a fault no line can show, a new entrance, and a day of works to come. */
private fun simulatedUpdates(now: LocalDateTime): List<ServiceUpdate> {
    val works = now.toLocalDate().plusDays(9).atStartOfDay()
    return listOf(
        ServiceUpdate(
            id = "fault",
            prominent = true,
            title = localized("שינויים בתנועת הרכבות", "Changes to train service", "Изменения в движении поездов", "تغييرات في حركة القطارات"),
            reason = localized("תקלה בחשמול", "Electrification fault", "Неисправность контактной сети", "عطل في شبكة الكهربة"),
            summary = localized(
                "ייתכנו עיכובים בכל הקווים.",
                "Trains on every line may be delayed.",
                "Возможны задержки на всех линиях.",
                "قد تتأخر القطارات على جميع الخطوط.",
            ),
            validity = DisruptionValidity(from = at(now, -60), to = at(now, 4 * 60)),
        ),
        ServiceUpdate(
            id = "entrance",
            title = localized("כניסה חדשה לתחנת ירושלים", "New entrance at Jerusalem station", "Новый вход на станцию Иерусалим", "مدخل جديد لمحطة القدس"),
            summary = localized("נפתחה כניסה נוספת לתחנה.", "Another entrance to the station has opened.", "Открыт ещё один вход на станцию.", "تم افتتاح مدخل آخر للمحطة."),
            stationIds = listOf("680"),
            validity = DisruptionValidity(from = at(now, -20 * 24 * 60)),
            link = "https://www.rail.co.il/updates",
        ),
        ServiceUpdate(
            id = "works",
            status = ServiceUpdateStatus.Upcoming,
            title = localized("שינויים בקו החוף", "Changes on the coastal line", "Изменения на прибрежной линии", "تغييرات على خط الساحل"),
            reason = localized("עבודות תשתית", "Infrastructure works", "Работы на инфраструктуре", "أعمال بنية تحتية"),
            summary = localized(
                "תחנות בנימינה וקיסריה-פרדס חנה ייסגרו.",
                "Binyamina and Caesarea-Pardes Hanna stations will be closed.",
                "Станции Биньямина и Кейсария-Пардес-Хана будут закрыты.",
                "ستُغلق محطتا بنيامينا وقيساريا-برديس حنا.",
            ),
            details = listOf(
                localized(
                    "רכבות נהריה – מודיעין יפעלו בשני חלקים: עד חדרה מערב, ומחיפה חוף הכרמל.",
                    "Nahariya – Modi'in trains run in two parts: up to Hadera West, and from Haifa Hof HaCarmel.",
                    "Поезда Нагария – Модиин ходят двумя частями: до Хадеры-Маарав и от Хайфы Хоф-ха-Кармель.",
                    "تعمل قطارات نهاريا – موديعين على جزأين: حتى الخضيرة غرب، ومن حيفا حوف هكرمل.",
                ),
                localized("היסעים יפעלו ללא עלות.", "Shuttle buses run free of charge.", "Бесплатные автобусы-шаттлы.", "تعمل حافلات بديلة مجانًا."),
            ),
            lineIds = listOf("1", "2", "3"),
            closures = listOf("1" to ("2300" to "3100"), "2" to ("2800" to "3100"), "3" to ("2300" to "3500")).map { (line, ends) ->
                LineClosure(line, DisruptionSection(ends.first, ends.second))
            },
            closedStationIds = listOf("2800", "2820"),
            stationIds = listOf("2800", "2820", "3100", "3700"),
            validity = DisruptionValidity(from = works.format(naive), to = works.plusHours(28).format(naive)),
            link = "https://www.rail.co.il/updates",
        ),
    )
}

/**
 * A made-up departure board for a station, to go with the snapshot: on every line through it, three trains each way
 * over the next hour and a half, with one running late, one cancelled, and the furthest off not yet seen live.
 */
fun simulatedStationDepartures(rail: RailLines, stationId: String, now: LocalDateTime): StationDepartures {
    val lines = rail.lines.filter { stationId in it.stationIds }
    return StationDepartures(
        schemaVersion = 1,
        stationId = stationId,
        generatedAt = now.toString(),
        realtime = DeparturesRealtime(available = true),
        lines = lines.mapIndexed { lineIndex, line ->
            val ends = listOf(line.stationIds.first(), line.stationIds.last())
            StationLineDepartures(
                lineId = line.id,
                directions = ends.filter { it != stationId }.mapIndexed { direction, towards ->
                    StationDepartureDirection(
                        towardsStationId = towards,
                        trains = (0..2).map { n ->
                            StationDeparture(
                                trainNumber = 400 + 100 * lineIndex + 2 * n + direction,
                                time = at(now, 7 + 30 * n + 5 * lineIndex + 3 * direction),
                                delayMinutes = if (n == 1 && direction == 0) 12 else if (n == 0 && lineIndex == 1) 4 else 0,
                                platform = 1 + direction,
                                destinationStationId = towards,
                                cancelled = n == 2 && lineIndex == 1 && direction == 1,
                                live = n < 2,
                            )
                        },
                    )
                },
            )
        },
    )
}

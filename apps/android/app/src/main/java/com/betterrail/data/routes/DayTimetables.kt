package com.betterrail.data.routes

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.temporal.ChronoUnit

/**
 * One answer of the timetable API, mapped once for every screen that reads it: the list's search, route details'
 * refresh and the change-station picker each derive their own result from it.
 */
class DayTimetable(
    /** The asked stations' routes, with their duration flags */
    val routes: List<RouteItem>,
    /** The open stations' trains the server added for the asked stations' empty hours; only the route list shows them */
    val alternative: List<RouteItem>,
    /**
     * The latest departure among every travel the answer came with, also those the app doesn't list: what the server
     * compares an asked time with (apps/api `asksAfterTheLastTrain`). Null when a travel's time can't be read, and
     * the answer is then never taken for another time's.
     */
    val lastDeparture: LocalDateTime?,
    /** The latest of those departures on the asked date itself */
    val lastDepartureOnDay: LocalDateTime?,
) {
    private val merged by lazy { mergeAlternativeRoutes(routes, alternative) }

    fun routes(withAlternative: Boolean): List<RouteItem> = if (withAlternative) merged else routes

    /**
     * The answer is the day's own timetable, the same for every hour from 04:00 that has a train after it: it has a
     * train on the asked date at or after the asked time. The server asks the rail API for every such hour at noon;
     * asked after the day's last train it asks again at the asked hour, and that answer (with the next day's trains)
     * is only that hour's.
     */
    fun isTheDaysAnswer(asked: LocalDateTime): Boolean = lastDepartureOnDay?.let { !it.isBefore(asked) } ?: false

    /** Asked at `time`, the server would send this same answer: it has a train at or after it (`asksAfterTheLastTrain`). */
    fun covers(time: LocalDateTime): Boolean = lastDeparture?.let { !it.isBefore(time) } ?: false

    /** An answer without a travel isn't kept: the timetable may have one the next time it is asked (as the server's own cache) */
    val isEmpty: Boolean get() = routes.isEmpty() && alternative.isEmpty() && lastDeparture == null
}

/** A timetable request as the API takes it: a date and an `HH:mm` hour, optionally through a change station. */
data class DayRequest(val originId: String, val destinationId: String, val time: LocalDateTime, val viaStationId: String? = null) {
    /**
     * Whether its answer can be another hour's. Before 04:00 the server sends the hour as asked (and the rail API
     * lists the evening before), and a search through a change station joins two searches the app can't see, from
     * 18:00 with the next day's too: each of those is only its own request's.
     */
    val sharesTheDay: Boolean get() = viaStationId == null && time.hour >= HOUR_SENT_AS_ASKED_UNTIL

    private companion object {
        /** apps/api `cacheFriendlyHour` */
        const val HOUR_SENT_AS_ASKED_UNTIL = 4
    }
}

/**
 * The timetables fetched in the last minute, under the search results built from them. The API answers an ordinary
 * daytime search with the whole day whatever hour is asked, so another time on a day just searched, and each trip
 * opened from its list, reads the day already here instead of downloading it again.
 *
 * A fetched day is reused for [FRESH_MS] and only where the server would answer the new request with the same
 * timetable ([DayTimetable.isTheDaysAnswer], [DayTimetable.covers]). Every other request (before 04:00, after the
 * day's last train, through a change station) is kept under its own hour and shared only with the same request.
 * Requests in flight are shared the same way. Fetches run in [scope], so a caller that stops waiting doesn't cancel
 * one that others joined.
 */
class DayTimetables(
    private val scope: CoroutineScope,
    private val clock: () -> Long,
    private val log: ((String) -> Unit)? = null,
    private val fetch: suspend (DayRequest) -> DayTimetable,
) {
    /**
     * The timetables one search or refresh read. Those it fetched itself count as fetched together, at the first
     * one's landing, so they also grow old together and the next refresh fetches them all at once.
     */
    class Reads {
        private var landing: Long? = null
        private var oldest: Long? = null

        @Synchronized
        internal fun landed(now: Long): Long = landing ?: now.also { landing = it }

        @Synchronized
        internal fun read(fetchedAt: Long) {
            oldest = minOf(oldest ?: fetchedAt, fetchedAt)
        }

        /** When the oldest timetable read was fetched: how old the result built from them really is. Null with none read. */
        val fetchedAt: Long? @Synchronized get() = oldest
    }

    /** `time` null: the day's own timetable, shared by every hour it covers */
    private data class Slot(val originId: String, val destinationId: String, val date: LocalDate, val viaStationId: String?, val time: LocalTime?)

    private class Entry(val day: DayTimetable, val fetchedAt: Long, val asked: LocalDateTime) {
        val isTheDaysAnswer = day.isTheDaysAnswer(asked)
    }

    private val lock = Any()
    // Least recently stored first
    private val entries = LinkedHashMap<Slot, Entry>()
    private val inFlight = HashMap<Slot, Deferred<Entry>>()
    // Bumped by clear; a fetch that started before it isn't kept
    private var generation = 0

    suspend fun get(request: DayRequest, reads: Reads = Reads()): DayTimetable {
        val asked = request.copy(time = request.time.truncatedTo(ChronoUnit.MINUTES))
        val exact = Slot(asked.originId, asked.destinationId, asked.time.toLocalDate(), asked.viaStationId, asked.time.toLocalTime())
        // This hour's own answer first: one asked after the last train is kept as its hour's, not as the day's
        var entry: Entry? = if (asked.sharesTheDay) fresh(exact) else null
        // Twice: a fetch joined in flight can turn out to be another hour's own answer, and the day is then asked for
        if (asked.sharesTheDay) repeat(2) { entry = entry ?: theDays(exact.copy(time = null), asked, reads) }
        return (entry ?: read(exact, asked, reads).first).also { reads.read(it.fetchedAt) }.day
    }

    /** "Delete all data": nothing fetched before it is kept or handed to a later request. */
    fun clear() = synchronized(lock) {
        generation++
        entries.clear()
        inFlight.clear()
    }

    /** How many timetables are kept (tests) */
    internal val size: Int get() = synchronized(lock) { entries.size }

    // ---------------------------------------------------------------------

    private fun fresh(slot: Slot): Entry? = synchronized(lock) {
        val now = clock()
        entries.values.removeAll { now - it.fetchedAt >= FRESH_MS }
        entries[slot]?.also { trace("HIT", slot) }
    }

    /** The day's own timetable if it answers `request` too; null when only the request's own hour can. */
    private suspend fun theDays(slot: Slot, request: DayRequest, reads: Reads): Entry? {
        val (entry, own) = read(slot, request, reads) { it.covers(request.time) } ?: return null
        // The answer to this very request is its answer, whatever it turned out to cover
        return entry.takeIf { own || it.asked == request.time || (it.isTheDaysAnswer && it.day.covers(request.time)) }
    }

    private suspend fun read(slot: Slot, request: DayRequest, reads: Reads): Pair<Entry, Boolean> = read(slot, request, reads) { true }!!

    /**
     * The slot's fresh entry, the fetch in flight for it, or a new fetch of `request`; with whether that fetch is this
     * call's own. Null when the fresh entry doesn't answer the request (`answers`).
     */
    private suspend fun read(slot: Slot, request: DayRequest, reads: Reads, answers: (DayTimetable) -> Boolean): Pair<Entry, Boolean>? {
        var own = false
        val running = synchronized(lock) {
            val now = clock()
            entries.values.removeAll { now - it.fetchedAt >= FRESH_MS }
            entries[slot]?.let { fresh ->
                trace(if (answers(fresh.day)) "HIT" else "NOT_COVERED", slot)
                return if (answers(fresh.day)) fresh to false else null
            }
            inFlight[slot]?.also { trace("JOIN_IN_FLIGHT", slot) } ?: run {
                own = true
                trace("FETCH", slot)
                val started = generation
                lateinit var fetching: Deferred<Entry>
                fetching = scope.async(start = kotlinx.coroutines.CoroutineStart.LAZY) {
                    try {
                        val day = fetch(request)
                        val now = clock()
                        Entry(day, reads.landed(now), request.time).also { store(slot, it, started) }
                    } finally {
                        synchronized(lock) { if (inFlight[slot] === fetching) inFlight.remove(slot) }
                    }
                }
                inFlight[slot] = fetching
                fetching.also { it.start() }
            }
        }
        return running.await() to own
    }

    private fun store(slot: Slot, entry: Entry, started: Int) = synchronized(lock) {
        if (generation != started || entry.day.isEmpty) return
        // An answer that isn't the day's own (asked after the last train) is only its hour's
        val kept = if (slot.time == null && !entry.isTheDaysAnswer) slot.copy(time = entry.asked.toLocalTime()) else slot
        entries.remove(kept)
        entries[kept] = entry
        val eldest = entries.keys.iterator()
        while (entries.size > CAPACITY) {
            eldest.next()
            eldest.remove()
        }
    }

    // Called under the lock; stations stay out of the log, as in the query cache's
    private fun trace(result: String, slot: Slot) {
        log?.invoke("day#${Integer.toHexString(slot.hashCode()).takeLast(6)} ${slot.date} ${slot.time ?: "day"} $result")
    }

    companion object {
        /** How long a fetched timetable stands in for a new download: what the server allows for trains about to leave (apps/api `SOON_MAX_AGE_MS`) */
        const val FRESH_MS = 60_000L
        /** A list with its later days, a search after midnight's two days, the change-station picker's first stations */
        private const val CAPACITY = 12
    }
}

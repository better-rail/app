package com.betterrail.data.ride

import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.Train
import com.betterrail.liveride.TextHighlight
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlin.math.roundToInt

/** RN `SemanticColor`: Android 17's notification text styles */
object SemanticColor {
    const val CAUTION = 3
    const val DANGER = 4
}

/** The server's ride statuses; `PrepareToExit` and `GetOff` only come from pushes. */
enum class LiveStatus(val wire: String) {
    Loading("loading"), WaitForTrain("waitForTrain"), InTransit("inTransit"), InExchange("inExchange"),
    Arrived("arrived"), Stale("stale"), PrepareToExit("prepareToExit"), GetOff("getOff");

    companion object {
        /** An unknown status reads as in transit */
        fun parse(value: String?) = entries.find { it.wire == value } ?: InTransit

        fun of(status: RideStatus) = when (status) {
            RideStatus.WaitForTrain -> WaitForTrain
            RideStatus.InTransit -> InTransit
            RideStatus.InExchange -> InExchange
            RideStatus.Arrived -> Arrived
            RideStatus.Stale -> Stale
            RideStatus.Loading -> Loading
        }
    }

    fun asRideStatus(): RideStatus? = when (this) {
        Loading -> RideStatus.Loading
        WaitForTrain -> RideStatus.WaitForTrain
        InTransit -> RideStatus.InTransit
        InExchange -> RideStatus.InExchange
        Arrived -> RideStatus.Arrived
        Stale -> RideStatus.Stale
        else -> null
    }
}

data class LiveRideState(
    val status: LiveStatus,
    val delay: Int,
    val nextStationId: Int,
    val rawStatus: String? = null,
    /** The platform the server last saw for the train being waited for; the stored route keeps the one from ride start */
    val platform: Int? = null,
)

/** The marker on the progress bar: platform number while waiting, ⇄ at a transfer, a dot while riding. */
enum class TrackerIcon(val wire: String) { Dot("dot"), Transfer("transfer"), Platform("platform") }

data class LiveRideStale(
    val title: String,
    val body: String,
    val untilMs: Long,
    val shortCriticalText: String,
    val stopActionText: String?,
    val progress: Int?,
    val maxProgress: Int?,
    val transferPoints: List<Int>,
    val highlights: List<TextHighlight>,
    val delayed: Boolean,
    val tracker: TrackerIcon,
)

/** What the notification shows (RN `LiveRideUpdatePayload`). */
data class LiveRideUpdate(
    val title: String,
    val body: String,
    val currentStop: Int,
    val totalStops: Int,
    val progress: Int,
    val maxProgress: Int,
    /** Progress values where the rider changes trains */
    val transferPoints: List<Int>,
    val isArrived: Boolean,
    val shortCriticalText: String,
    val stopActionText: String?,
    val stale: LiveRideStale?,
    val staleAfterMs: Long,
    val alertOnce: Boolean,
    val highlights: List<TextHighlight>,
    /** Paints the rest of the track red, and the marker */
    val delayed: Boolean,
    val tracker: TrackerIcon,
    val trackerLabel: String? = null,
)

/** The texts the notification uses, keyed by their RN i18n keys, so tests can see which one was picked. */
interface LiveRideTexts {
    fun text(key: String, vararg args: Any): String
    fun stationName(id: Int): String
    fun formatTime(epochMs: Long): String
}

/** Where the notification goes, and where the ride's route is kept for pushes that arrive while the app isn't running. */
interface LiveRideBridge {
    fun update(update: LiveRideUpdate)
    fun cancel()
}

interface RideRouteStore {
    fun route(): RouteItem?
    fun saveRoute(route: RouteItem)
    fun clear()
    /** Whether a ride id is stored: a route alone (left by a refresh racing a Stop) is no ride */
    fun hasRide(): Boolean = true
    /** When the ride started (device clock), or null for a ride the RN app started */
    fun startedAt(): Long?
    /** The send time of the newest push the notification shows */
    fun lastUpdateAt(): Long?
    /** @param arrivalDelay the delay an `arrived` push reported, for the ride history */
    fun acceptUpdate(sentAt: Long, arrivalDelay: Int?)
}

/** How far the push server's clock may run behind the device's when a ride starts */
private const val CLOCK_SLACK_MS = 30_000L

/**
 * Live ride pushes carry no ride id, so their send time tells them apart: one sent before this ride started belongs
 * to an earlier ride, and one older than the update on screen arrived out of order.
 */
fun shouldAcceptLiveUpdate(sentAt: Long, startedAt: Long?, lastAcceptedAt: Long?): Boolean =
    (startedAt == null || sentAt >= startedAt - CLOCK_SLACK_MS) && (lastAcceptedAt == null || sentAt >= lastAcceptedAt)

/** Delays shorter than this are routine, so they're shown without color */
const val SIGNIFICANT_DELAY_MINUTES = 5
const val STALE_AFTER_MS = 135_000L
private const val SEGMENT_SCALE = 100
private const val SEPARATOR = " · "

/**
 * Orders what reads the ride and posts its notification against what ends it, in every process path (a push, the
 * notification's Stop receiver, the stale timer): a stop either happens first (nothing is posted) or cancels what was.
 */
object LiveRideLock

/**
 * Port of live-ride-controller.ts: turns the ride's route and a push (or the ride's start) into the live ride
 * notification. Pure apart from its [bridge] and [store], so it runs the same from the app, a push or a test.
 */
class LiveRideController(
    private val bridge: LiveRideBridge,
    private val store: RideRouteStore,
    private val texts: LiveRideTexts,
    private val now: () -> Long = System::currentTimeMillis,
) {
    fun start(route: RouteItem) {
        synchronized(LiveRideLock) {
            store.saveRoute(route)
            val time = now()
            val nextStationId = findClosestStationInRoute(route, time)
            val train = getTrainFromStationId(route, nextStationId)
            // Status and countdown from the same forecast
            val delay = rideStateDelay(route, nextStationId, time)
            val status = getRideStatus(route, train, nextStationId, delay, time)
            render(route, LiveRideState(LiveStatus.of(status), delay, nextStationId))
        }
    }

    /** Applies a `live-ride` push sent at `sentAt` to the stored route; ignored once the ride is over, or when stale. */
    fun processIncomingPush(data: Map<String, String>, sentAt: Long) {
        synchronized(LiveRideLock) {
            if (data["type"] != "live-ride") return
            if (!store.hasRide()) return
            val route = store.route() ?: return
            if (!shouldAcceptLiveUpdate(sentAt, store.startedAt(), store.lastUpdateAt())) return
            val status = LiveStatus.parse(data["status"])
            val delay = data["delay"]?.toDoubleOrNull()?.toInt()
            store.acceptUpdate(sentAt, arrivalDelay = delay.takeIf { status == LiveStatus.Arrived })
            val state = LiveRideState(
                status = status,
                delay = delay ?: 0,
                nextStationId = data["nextStationId"]?.toDoubleOrNull()?.toInt() ?: 0,
                rawStatus = data["status"],
                platform = data["platform"]?.toDoubleOrNull()?.toInt()?.takeIf { it != 0 },
            )
            render(route, state, parseAlert(data["alert"] ?: data["notifee"]))
        }
    }

    // The last state shown, so a language change can redraw the same ride in the new language
    @Volatile private var lastState: LiveRideState? = null

    /** Redraws the ride's notification in the current language (after a language change); nothing without a ride. */
    fun rerender() {
        synchronized(LiveRideLock) {
            val route = store.route() ?: return
            val state = lastState ?: run {
                val time = now()
                val nextStationId = findClosestStationInRoute(route, time)
                val train = getTrainFromStationId(route, nextStationId)
                val delay = rideStateDelay(route, nextStationId, time)
                LiveRideState(LiveStatus.of(getRideStatus(route, train, nextStationId, delay, time)), delay, nextStationId)
            }
            render(route, state)
        }
    }

    fun stop() {
        synchronized(LiveRideLock) {
            lastState = null
            store.clear()
            runCatching { bridge.cancel() }
        }
    }

    private data class Alert(val title: String?, val body: String?)

    private fun parseAlert(json: String?): Alert? {
        val obj = json?.let { runCatching { Json.parseToJsonElement(it) as? JsonObject }.getOrNull() } ?: return null
        fun field(name: String) = (obj[name] as? JsonPrimitive)?.contentOrNull?.trim()
        val title = field("title")
        val body = field("body") ?: field("text")
        return if (!title.isNullOrEmpty() || !body.isNullOrEmpty()) Alert(title, body) else null
    }

    private fun render(route: RouteItem, state: LiveRideState, alert: Alert? = null) {
        lastState = state
        val (currentIndex, totalStations) = rideProgress(route, state.nextStationId)
        val isArrived = state.status == LiveStatus.Arrived
        val minutes = targetDate(route, state)?.let { minutesUntil(it, now()) }
        val defaults = notificationText(route, state, currentIndex, totalStations)
        val bar = barProgress(route, state)
        val (tracker, trackerLabel) = tracker(route, state)
        bridge.update(
            LiveRideUpdate(
                title = alert?.title?.takeIf { it.isNotEmpty() } ?: defaults.title,
                body = alert?.body?.takeIf { it.isNotEmpty() } ?: defaults.body,
                currentStop = bar.currentStop,
                totalStops = bar.totalStops,
                progress = bar.progress,
                maxProgress = bar.maxProgress,
                transferPoints = bar.transferPoints,
                isArrived = isArrived,
                shortCriticalText = chipText(state, minutes),
                stopActionText = if (isArrived) null else texts.text("ride.stopRide"),
                stale = if (isArrived) null else staleContent(route, state, bar),
                staleAfterMs = STALE_AFTER_MS,
                // The server attaches an alert once per milestone, and re-sends the state every minute without it
                alertOnce = alert == null,
                highlights = defaults.highlights,
                delayed = state.delay >= SIGNIFICANT_DELAY_MINUTES,
                tracker = tracker,
                trackerLabel = trackerLabel,
            ),
        )
    }

    private fun targetDate(route: RouteItem, state: LiveRideState): Long? {
        val train = getTrainFromStationId(route, state.nextStationId) ?: route.trains.first()
        val departure = train.departureTime.epochMs() + state.delay * MINUTE_MS
        if (state.status == LiveStatus.Loading) return departure
        // prepareToExit and getOff end on the train's arrival, as any status besides waiting and in transit does
        val status = state.status.asRideStatus() ?: RideStatus.Arrived
        return getStatusEndDate(route, status, state.delay, state.nextStationId, now()) ?: departure
    }

    private fun isBoarding(status: LiveStatus) = status == LiveStatus.WaitForTrain || status == LiveStatus.InExchange || status == LiveStatus.Loading

    private fun trainInfo(train: Train, platform: Int = train.originPlatform) =
        texts.text("ride.trainInfo", train.trainNumber, train.lastStopStationId?.let(texts::stationName).orEmpty(), platform)

    private fun hours(count: Int) = when (count) {
        1 -> texts.text("ride.hoursOne")
        2 -> texts.text("ride.hoursTwo")
        else -> texts.text("ride.hoursCount", count)
    }

    private fun duration(base: String, minutes: Int): String {
        if (minutes < 60) return texts.text(base, minutes)
        val h = minutes / 60
        val m = minutes % 60
        return if (m > 0) texts.text("${base}HoursAndMinutes", hours(h), m) else texts.text("${base}Hours", hours(h))
    }

    fun formatArrivingIn(minutes: Int) = duration("ride.arrivingIn", minutes)

    fun formatDepartsIn(minutes: Int) = duration("ride.departsIn", minutes)

    private fun chipText(state: LiveRideState, minutes: Int?): String = when {
        state.status == LiveStatus.Stale -> texts.text("ride.chipNoSignal")
        state.status == LiveStatus.Arrived -> texts.text("ride.arrived")
        minutes != null && minutes > 0 && minutes >= 60 ->
            if (minutes % 60 > 0) texts.text("ride.chipInHoursAndMinutes", minutes / 60, minutes % 60) else texts.text("ride.chipInHours", minutes / 60)
        minutes != null && minutes > 0 -> texts.text("ride.chipInMinutes", minutes)
        minutes != null -> texts.text("ride.chipNow")
        state.delay > 0 -> texts.text("ride.chipDelay", state.delay)
        else -> texts.text("ride.chipOnTime")
    }

    private data class Bar(val currentStop: Int, val totalStops: Int, val progress: Int, val maxProgress: Int, val transferPoints: List<Int>)

    /** The train the ride is on, or waiting for. A transfer station ends one train and starts the next. */
    private fun currentTrainIndex(route: RouteItem, state: LiveRideState): Int {
        val id = state.nextStationId
        val byStop = route.trains.indexOfFirst { train -> train.stopStations.any { it.stationId == id } }
        if (byStop >= 0) return byStop
        val byOrigin = route.trains.indexOfFirst { it.originStationId == id }
        val byDestination = route.trains.indexOfFirst { it.destinationStationId == id }
        val preferred = if (state.status == LiveStatus.InExchange) listOf(byOrigin, byDestination) else listOf(byDestination, byOrigin)
        return preferred.firstOrNull { it >= 0 } ?: 0
    }

    private fun tracker(route: RouteItem, state: LiveRideState): Pair<TrackerIcon, String?> {
        if (state.status == LiveStatus.InExchange) return TrackerIcon.Transfer to null
        if (state.status == LiveStatus.WaitForTrain) {
            val platform = state.platform ?: route.trains.getOrNull(currentTrainIndex(route, state))?.originPlatform
            if (platform != null && platform != 0) return TrackerIcon.Platform to platform.toString()
        }
        return TrackerIcon.Dot to null
    }

    /** One bar for the whole trip: a segment per leg between stops across every train, each transfer marked as a point. */
    private fun barProgress(route: RouteItem, state: LiveRideState): Bar {
        val legCounts = route.trains.map { it.stopStations.size + 1 }
        val offsets = legCounts.indices.map { legCounts.take(it).sum() }
        val totalLegs = maxOf(legCounts.sum(), 1)
        val maxProgress = totalLegs * SEGMENT_SCALE
        val transferPoints = offsets.drop(1).map { it * SEGMENT_SCALE }
        fun bar(progress: Int) = Bar(progress / SEGMENT_SCALE, totalLegs, progress, maxProgress, transferPoints)

        if (state.status == LiveStatus.WaitForTrain) return bar(0)
        if (state.status == LiveStatus.Arrived) return bar(maxProgress)

        val trainIndex = currentTrainIndex(route, state)
        // At a transfer the tracker waits at the transfer point, keeping the progress made so far
        if (state.status == LiveStatus.InExchange) return bar(offsets[trainIndex] * SEGMENT_SCALE)
        // The server sends getOff before every train's last stop, including a transfer
        if (state.status == LiveStatus.GetOff || state.rawStatus == "getOff") return bar((offsets[trainIndex] + legCounts[trainIndex]) * SEGMENT_SCALE)

        val train = route.trains[trainIndex]
        val stops = train.stopStations
        val stopIndex = stops.indexOfFirst { it.stationId == state.nextStationId }
        val legIndex = if (stopIndex >= 0) stopIndex else stops.size
        val delayMs = state.delay * MINUTE_MS
        val legStart = (if (legIndex == 0) train.departureTime else stops[legIndex - 1].departureTime).epochMs() + delayMs
        val legEnd = (if (legIndex == stops.size) train.arrivalTime else stops[legIndex].arrivalTime).epochMs() + delayMs
        val fraction = if (legEnd > legStart) ((now() - legStart).toDouble() / (legEnd - legStart)).coerceIn(0.0, 1.0) else 0.0
        val progress = ((offsets[trainIndex] + legIndex + fraction) * SEGMENT_SCALE).roundToInt()
        return bar(progress.coerceIn(0, maxProgress))
    }

    private fun staleContent(route: RouteItem, state: LiveRideState, bar: Bar): LiveRideStale {
        val lastTrain = route.trains.last()
        val stale = LiveRideState(LiveStatus.Stale, state.delay, lastTrain.destinationStationId)
        val text = notificationText(route, stale, 0, 0)
        return LiveRideStale(
            title = text.title,
            body = text.body,
            untilMs = route.arrivalTime.epochMs() + state.delay * MINUTE_MS,
            shortCriticalText = chipText(stale, null),
            stopActionText = texts.text("ride.stopRide"),
            progress = bar.progress,
            maxProgress = bar.maxProgress,
            transferPoints = bar.transferPoints,
            highlights = text.highlights,
            delayed = state.delay >= SIGNIFICANT_DELAY_MINUTES,
            tracker = TrackerIcon.Dot,
        )
    }

    private data class Text(val title: String, val body: String, val highlights: List<TextHighlight>)

    private fun join(vararg parts: String?) = parts.filterNot { it.isNullOrEmpty() }.joinToString(SEPARATOR)

    private fun notificationText(route: RouteItem, state: LiveRideState, currentIndex: Int, totalStations: Int): Text {
        val target = targetDate(route, state)
        val rideTo = texts.text("plan.rideTo", texts.stationName(route.trains.last().destinationStationId))
        // The new time already includes the delay; the fragment says why it moved, in red once it's significant
        val delayText = if (state.delay > 0) "${state.delay} ${texts.text("routes.delayTime")}" else null
        val highlights = if (delayText != null && state.delay >= SIGNIFICANT_DELAY_MINUTES) listOf(TextHighlight(delayText, SemanticColor.DANGER)) else emptyList()

        if (state.status == LiveStatus.Stale) {
            val issues = texts.text("ride.connectionIssues")
            return Text(
                title = target?.let { texts.text("ride.arrivingAt", texts.formatTime(it)) } ?: rideTo,
                body = join(delayText, rideTo, issues),
                highlights = highlights + TextHighlight(issues, SemanticColor.CAUTION),
            )
        }
        if (state.status == LiveStatus.Arrived) return Text(texts.text("ride.arrived"), texts.text("ride.greeting"), emptyList())

        if (isBoarding(state.status)) {
            // The server's status can disagree with the stored route, so fall back rather than read a missing train
            val train = getTrainFromStationId(route, state.nextStationId) ?: route.trains.first()
            val body = join(delayText, trainInfo(train, state.platform ?: train.originPlatform))
            if (target == null) return Text(rideTo, body, highlights)
            val minutes = minutesUntil(target, now())
            val countdown = if (minutes < 2) texts.text("ride.departsNow") else formatDepartsIn(minutes)
            return Text(join(countdown, texts.formatTime(target)), body, highlights)
        }

        if (target == null) return Text(rideTo, join(delayText, rideTo), highlights)
        val title = join(formatArrivingIn(minutesUntil(target, now())), texts.formatTime(target))
        val stopsLeft = totalStations - currentIndex
        val progressText = when {
            state.status == LiveStatus.GetOff || state.rawStatus == "getOff" -> texts.text("ride.getOff")
            // (0, 0) when the station isn't in the route, which would read "get off in 0 stops"
            stopsLeft <= 0 -> trainInfo(getTrainFromStationId(route, state.nextStationId) ?: route.trains.first())
            stopsLeft == 1 -> texts.text("ride.getOffNextStop")
            else -> texts.text("ride.getOffInStops", stopsLeft)
        }
        return Text(title, join(delayText, progressText), highlights)
    }
}

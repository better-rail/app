package com.betterrail.widget

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Log
import android.util.LruCache
import com.betterrail.data.prefs.AppStores
import com.betterrail.data.routes.RouteApi
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.time.IsraelTime
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.mapLatest
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.time.LocalDateTime
import java.time.ZonedDateTime
import javax.inject.Inject
import javax.inject.Singleton

/** The placed widgets' routes and schedules: one source for the widgets, their worker and the app. */
@Singleton
class WidgetRepository @Inject constructor(
    @ApplicationContext private val context: Context,
    private val stores: AppStores,
    private val routeApi: RouteApi,
    private val stations: StationsRepository,
) {
    val configs = WidgetConfigStore(context)
    private val schedules: Flow<WidgetSchedules> = stores.widgetSchedules.data.catch { emit(WidgetSchedules()) }
    private val fetchLock = Mutex()

    /** Bumped whenever time alone changes what a widget shows, so a widget whose session is still open redraws. */
    private val tick = MutableStateFlow(0L)

    private val photos = object : LruCache<String, Bitmap>(PHOTO_CACHE_BYTES) {
        override fun sizeOf(key: String, value: Bitmap) = value.byteCount
    }

    fun placedWidgets(): List<Pair<Int, WidgetFamily>> {
        val manager = AppWidgetManager.getInstance(context) ?: return emptyList()
        return WidgetFamily.entries.flatMap { family ->
            runCatching { manager.getAppWidgetIds(ComponentName(context, family.receiver)).toList() }.getOrDefault(emptyList()).map { it to family }
        }
    }

    /** Placed widgets that have a route: only these need schedules fetched (one asking for a route doesn't) */
    suspend fun configuredWidgets(): List<Pair<Int, WidgetFamily>> = placedWidgets().filter { (id, _) -> runCatching { configs.get(id) }.getOrNull() != null }

    private fun israelNow(): ZonedDateTime = ZonedDateTime.now(IsraelTime.zone)

    private fun keyFor(config: WidgetConfig, now: ZonedDateTime): String {
        val (origin, destination) = WidgetDirection.effectiveRoute(config, now)
        return WidgetSchedules.key(origin, destination, config.maxChanges)
    }

    /** The widget's texts, redrawn on any change to its config, its schedule or the clock. */
    fun observe(appWidgetId: Int, family: WidgetFamily): Flow<WidgetUi> =
        combine(configs.config(appWidgetId), schedules, tick) { config, all, _ -> config to all }
            .mapLatest { (config, all) -> ui(config, all, family) }
            .distinctUntilChanged()

    suspend fun snapshot(appWidgetId: Int, family: WidgetFamily): WidgetUi =
        ui(configs.get(appWidgetId), schedules.first(), family)

    private suspend fun ui(config: WidgetConfig?, all: WidgetSchedules, family: WidgetFamily): WidgetUi {
        val now = israelNow()
        val route = config?.let { WidgetDirection.effectiveRoute(it, now) }
        val schedule = config?.let { all.routes[keyFor(it, now)] }
        val status = WidgetStatus.of(route, schedule, now.toLocalDateTime())
        val photo = (status as? WidgetStatus.Routed)?.originId?.let { photo(it) }
        return WidgetUiFactory(context, stations).build(status, family, config, photo)
    }

    /** Whether a widget's schedule is missing or old enough to fetch, unless a fetch just failed. */
    suspend fun isStale(appWidgetId: Int): Boolean {
        val config = configs.get(appWidgetId) ?: return false
        val now = israelNow()
        val schedule = schedules.first().routes[keyFor(config, now)]
        val recentFailure = schedule != null && System.currentTimeMillis() - schedule.failedAt < FAILURE_BACKOFF_MS
        return !recentFailure && WidgetScheduleLogic.needsRefresh(schedule, now.toLocalDateTime(), System.currentTimeMillis())
    }

    /**
     * Fetches every placed widget's stale schedule and drops schedules nothing shows any more. A route that just failed
     * waits out its backoff unless it's forced: all routes (the clock changed) or one widget's (its Retry, a new route).
     * True when a fetch failed.
     */
    suspend fun refresh(forceAll: Boolean = false, forceWidgetId: Int? = null): Boolean = fetchLock.withLock {
        val placed = placedWidgets()
        val now = israelNow()
        val prefs = configs.data.first()
        val forcedKey = forceWidgetId?.let { prefs.widgetConfig(it) }?.let { keyFor(it, now) }
        val placedConfigs = placed.mapNotNull { (id, _) -> prefs.widgetConfig(id) }
        val wanted = placedConfigs.associateBy { keyFor(it, now) }
        // A reversible widget's other direction stays cached, so tapping back shows it at once
        val kept = wanted.keys + placedConfigs.filter { it.allowRouteReversal || it.autoReverseRoute }.flatMap {
            listOf(WidgetSchedules.key(it.originId, it.destinationId, it.maxChanges), WidgetSchedules.key(it.destinationId, it.originId, it.maxChanges))
        }
        val current = schedules.first().routes
        val fetched = mutableMapOf<String, WidgetRouteSchedule>()
        var failed = false
        for ((key, config) in wanted) {
            val existing = current[key]
            val forced = forceAll || key == forcedKey
            val nowMillis = System.currentTimeMillis()
            if (!forced) {
                if (!WidgetScheduleLogic.needsRefresh(existing, now.toLocalDateTime(), nowMillis)) continue
                if (existing != null && nowMillis - existing.failedAt in 0 until FAILURE_BACKOFF_MS) continue
            }
            val (origin, destination) = WidgetDirection.effectiveRoute(config, now)
            fetched[key] = try {
                val trains = WidgetScheduleLogic.fetch({ routeApi.getRoutes(origin, destination, it) }, IsraelTime.now(), config.maxChanges)
                WidgetRouteSchedule(fetchedAt = System.currentTimeMillis(), trains = trains)
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                Log.w(TAG, "Widget schedule fetch failed: ${e.javaClass.simpleName}")
                failed = true
                (existing ?: WidgetRouteSchedule()).copy(failedAt = System.currentTimeMillis())
            }
        }
        // One write, so open widgets redraw once
        stores.widgetSchedules.updateData { it.copy(routes = (it.routes + fetched).filterKeys { key -> key in kept }) }
        failed
    }

    /** When a widget next changes without new data: its first train leaves, or the morning/evening direction flips. */
    suspend fun nextChange(): LocalDateTime? {
        val placed = placedWidgets().map { it.first }.toSet()
        val prefs = configs.data.first()
        val now = israelNow()
        val active = placed.mapNotNull { prefs.widgetConfig(it) }
        val routes = schedules.first().routes
        val departure = WidgetScheduleLogic.nextDeparture(active.mapNotNull { routes[keyFor(it, now)] }, now.toLocalDateTime())
        val window = if (active.any { it.autoReverseRoute }) {
            java.time.Instant.ofEpochMilli(WidgetDirection.nextWindowStart(now)).atZone(IsraelTime.zone).toLocalDateTime()
        } else {
            null
        }
        // "Tomorrow" becomes "next train" at Israel midnight
        val midnight = if (departure != null) now.toLocalDate().plusDays(1).atStartOfDay() else null
        return listOfNotNull(departure, window, midnight).minOrNull()
    }

    fun touch() {
        tick.value = System.nanoTime()
    }

    /** Under the fetch lock, so a refresh in flight can't write the old routes back afterwards. */
    suspend fun clearAll() = fetchLock.withLock {
        configs.clearAll()
        stores.widgetSchedules.updateData { WidgetSchedules() }
    }

    /** The origin's photo, scaled down: a widget update carries its bitmaps across processes. */
    suspend fun photo(stationId: String): Bitmap? {
        photos.get(stationId)?.let { return it }
        val file = stations[stationId]?.image ?: return null
        return withContext(Dispatchers.IO) {
            runCatching {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                context.assets.open("stations/$file").use { BitmapFactory.decodeStream(it, null, bounds) }
                var sample = 1
                while (bounds.outWidth / (sample * 2) >= PHOTO_WIDTH) sample *= 2
                val options = BitmapFactory.Options().apply { inSampleSize = sample; inPreferredConfig = Bitmap.Config.RGB_565 }
                context.assets.open("stations/$file").use { BitmapFactory.decodeStream(it, null, options) }
            }.getOrNull()?.also { photos.put(stationId, it) }
        }
    }

    /**
     * What the RN widget left behind: its Room cache, display and navigation preferences, and its once-a-minute
     * alarm, which would otherwise keep firing at a receiver that no longer exists.
     */
    fun removeLegacyLeftovers() {
        val database = context.getDatabasePath("widget_database")
        if (database.exists()) {
            for (suffix in listOf("", "-journal", "-wal", "-shm")) File(database.path + suffix).delete()
        }
        for (name in listOf("widget_display_state", "widget_navigation")) context.deleteSharedPreferences(name)
        val legacyAlarm = Intent().setComponent(ComponentName(context.packageName, "com.betterrail.widget.scheduler.WidgetUpdateReceiver"))
            .setAction("com.betterrail.widget.UPDATE_ALL_WIDGETS")
        PendingIntent.getBroadcast(context, 0, legacyAlarm, PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE)?.let { pending ->
            context.getSystemService(AlarmManager::class.java)?.cancel(pending)
            pending.cancel()
        }
    }

    private companion object {
        const val TAG = "Widgets"
        const val PHOTO_WIDTH = 400
        const val PHOTO_CACHE_BYTES = 4 * 1024 * 1024
        const val FAILURE_BACKOFF_MS = 5 * 60_000L
    }
}

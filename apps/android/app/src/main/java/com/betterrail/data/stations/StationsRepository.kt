package com.betterrail.data.stations

import android.content.Context
import android.util.Log
import com.betterrail.data.api.SERVER_BASE_URL
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import java.io.File
import javax.inject.Inject
import javax.inject.Singleton

/**
 * The station list: the one the app ships (assets/stations.json), or a newer one it downloaded from the server's
 * railway catalogue ([StationsCatalogue]). [refresh] asks the server when the app opens.
 */
@Singleton
class StationsRepository @Inject constructor(
    @ApplicationContext private val context: Context,
    private val client: dagger.Lazy<OkHttpClient>,
) {
    private class Loaded(val stations: List<Station>) {
        val byId by lazy { stations.associateBy { it.id } }

        // Built on the first search, not at launch
        val search by lazy { StationSearch(stations) }
    }

    @Volatile private var loaded: Loaded? = null
    private val refreshing = Mutex()

    private val cache by lazy {
        val shipped = runCatching { context.assets.open("catalogue-manifest.json").use { it.readBytes().decodeToString() } }.getOrNull()
        StationsCache(File(context.filesDir, "catalogue"), shipped?.let(StationsCatalogue::manifest)?.stations)
    }

    // The photos the app ships, by the name the catalogue knows them under
    private val photos by lazy {
        context.assets.list("stations").orEmpty().associateBy { it.substringBeforeLast('.') }
    }

    private fun current(): Loaded = loaded ?: synchronized(this) { loaded ?: Loaded(load()).also { loaded = it } }

    private fun load(): List<Station> =
        cache.read()?.let { StationsCatalogue.stations(it, photos) }
            ?: context.assets.open("stations.json").use { stream -> json.decodeFromString<List<Station>>(stream.readBytes().decodeToString()) }

    // Parsed once, off the main thread by the app's startup (BetterRailApplication.ready)
    val stations: List<Station> get() = current().stations

    /** A station can outlive its entry in the list (old favorites, recent searches), so lookups are nullable. */
    operator fun get(id: String?): Station? = id?.let(current().byId::get)

    fun search(query: String): List<Station> = if (query.isEmpty()) emptyList() else current().search.search(query)

    /**
     * Asks the server for a newer station list than the one in use, and puts it in use: lookups and searches from here
     * on read it. Offline, or with nothing new, the list stays as it is. Returns whether it changed.
     */
    suspend fun refresh(): Boolean = refreshing.withLock {
        try {
            val changed = StationsRefresher(client.get(), SERVER_BASE_URL, cache) { StationsCatalogue.stations(it, photos) != null }.refresh()
            if (changed) synchronized(this) { loaded = Loaded(load()) }
            changed
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.i("BetterRail", "Stations not refreshed: ${e.message}")
            false
        }
    }

    private companion object {
        val json = Json { ignoreUnknownKeys = true }
    }
}

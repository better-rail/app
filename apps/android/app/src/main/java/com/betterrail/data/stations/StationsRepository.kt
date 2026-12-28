package com.betterrail.data.stations

import android.content.Context
import com.betterrail.data.catalogue.CataloguePart
import com.betterrail.data.catalogue.CatalogueStore
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.serialization.json.Json
import javax.inject.Inject
import javax.inject.Singleton

/**
 * The station list: the one the app ships (assets/stations.json), or a newer one it downloaded from the server's
 * railway catalogue ([StationsCatalogue]).
 */
@Singleton
class StationsRepository @Inject constructor(
    @ApplicationContext private val context: Context,
    private val catalogue: CatalogueStore,
) {
    private class Loaded(val stations: List<Station>) {
        val byId by lazy { stations.associateBy { it.id } }

        // Built on the first search, not at launch
        val search by lazy { StationSearch(stations) }
    }

    @Volatile private var loaded: Loaded? = null

    // The photos the app ships, by the name the catalogue knows them under
    private val photos by lazy {
        context.assets.list("stations").orEmpty().associateBy { it.substringBeforeLast('.') }
    }

    private fun current(): Loaded = loaded ?: synchronized(this) { loaded ?: Loaded(load()).also { loaded = it } }

    private fun load(): List<Station> =
        catalogue.cache(CataloguePart.Stations).read()?.let { StationsCatalogue.stations(it, photos) }
            ?: context.assets.open("stations.json").use { stream -> json.decodeFromString<List<Station>>(stream.readBytes().decodeToString()) }

    // Parsed once, off the main thread by the app's startup (BetterRailApplication.ready)
    val stations: List<Station> get() = current().stations

    /** A station can outlive its entry in the list (old favorites, recent searches), so lookups are nullable. */
    operator fun get(id: String?): Station? = id?.let(current().byId::get)

    fun search(query: String): List<Station> = if (query.isEmpty()) emptyList() else current().search.search(query)

    /** Whether a downloaded list can be used */
    fun reads(text: String): Boolean = StationsCatalogue.stations(text, photos) != null

    /** Reads the list again after a download changed it ([com.betterrail.data.catalogue.CatalogueRepository]). */
    fun reload() = synchronized(this) { loaded = Loaded(load()) }

    private companion object {
        val json = Json { ignoreUnknownKeys = true }
    }
}

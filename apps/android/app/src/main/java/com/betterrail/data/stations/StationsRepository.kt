package com.betterrail.data.stations

import android.content.Context
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.serialization.json.Json
import javax.inject.Inject
import javax.inject.Singleton

@Singleton
class StationsRepository @Inject constructor(@ApplicationContext context: Context) {

    // Parsed once, off the main thread by the app's startup (BetterRailApplication.ready)
    val stations: List<Station> by lazy {
        context.assets.open("stations.json").use { stream -> json.decodeFromString<List<Station>>(stream.readBytes().decodeToString()) }
    }

    private val byId by lazy { stations.associateBy { it.id } }

    // Built on the first search, not at launch
    private val search by lazy { StationSearch(stations) }

    /** A station can outlive its entry in the list (old favorites, recent searches), so lookups are nullable. */
    operator fun get(id: String?): Station? = id?.let(byId::get)

    fun search(query: String): List<Station> = if (query.isEmpty()) emptyList() else search.search(query)

    private companion object {
        val json = Json { ignoreUnknownKeys = true }
    }
}

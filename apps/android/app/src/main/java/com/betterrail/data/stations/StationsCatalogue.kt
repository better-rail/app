package com.betterrail.data.stations

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** The stations part of the railway catalogue, as the server has it (see `data.catalogue`). */
object StationsCatalogue {
    @Serializable
    private data class StationsPart(val stations: List<Station>)

    private val json = Json { ignoreUnknownKeys = true }

    /**
     * The stations of a downloaded part; null for one that doesn't read or lists none, which must not replace the list
     * in use. The catalogue names a station's photo without its extension: [photos] gives the file the app ships for
     * it, and a station whose photo this build doesn't have shows none.
     */
    fun stations(text: String, photos: Map<String, String>): List<Station>? =
        runCatching { json.decodeFromString<StationsPart>(text).stations }.getOrNull()
            ?.takeIf { it.isNotEmpty() }
            ?.map { station -> station.copy(image = station.image?.let(photos::get)) }
}

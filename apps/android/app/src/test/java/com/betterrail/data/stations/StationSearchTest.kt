package com.betterrail.data.stations

import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

// Ported from packages/stations/src/search.test.ts, against the generated station list
class StationSearchTest {
    private val stations: List<Station> = Json { ignoreUnknownKeys = true }
        .decodeFromString(File("src/main/assets/stations.json").readText())
    private val search = StationSearch(stations)
    private fun topResult(query: String) = search.search(query).firstOrNull()?.id

    @Test
    fun hebrewToQwertyMapsLettersToTheirKeys() {
        assertEquals("vakuo", hebrewToQwerty("השלום"))
        assertEquals(",k tchc", hebrewToQwerty("תל אביב"))
    }

    @Test
    fun findsStationsTypedWithTheKeyboardLeftOnEnglish() {
        val haifa = search.search("jhpv").take(3)
        assertTrue(haifa.all { it.hebrew.startsWith("חיפה") })
        for (station in stations) assertEquals(station.english, station.id, topResult(hebrewToQwerty(station.hebrew)))
    }

    @Test
    fun findsHebrewAliasesTypedOnAnEnglishKeyboard() {
        assertEquals("3700", topResult(hebrewToQwerty("ארלוזרוב")))
    }

    @Test
    fun stillRanksEnglishNamesFirst() {
        for (station in stations) assertEquals(station.english, station.id, topResult(station.english))
    }
}

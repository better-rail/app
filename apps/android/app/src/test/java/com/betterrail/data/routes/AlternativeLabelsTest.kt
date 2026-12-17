package com.betterrail.data.routes

import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.Station
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

// The station an open station's train card names, against the generated station list
class AlternativeLabelsTest {
    private val stations: Map<String, Station> = Json { ignoreUnknownKeys = true }
        .decodeFromString<List<Station>>(File("src/main/assets/stations.json").readText())
        .associateBy { it.id }

    private fun labelName(openId: String, pickedId: String, language: AppLanguage) =
        alternativeLabelName(stations.getValue(openId).name(language), stations.getValue(pickedId).name(language))

    @Test
    fun `Savidor beside HaShalom drops the shared city`() {
        assertEquals("סבידור מרכז", labelName("3700", "4600", AppLanguage.Hebrew))
        assertEquals("Savidor Center", labelName("3700", "4600", AppLanguage.English))
        assertEquals("Мерказ - Центральная", labelName("3700", "4600", AppLanguage.Russian))
    }

    @Test
    fun `a city spelled differently keeps the full name`() {
        // Arabic spells Tel Aviv one way for Savidor and another for HaShalom
        assertEquals("تل ابيب – ساڤيدور المركز", labelName("3700", "4600", AppLanguage.Arabic))
    }

    @Test
    fun `HaShmona beside Bat Galim`() {
        assertEquals("מרכז השמונה", labelName("2100", "2200", AppLanguage.Hebrew))
        // "Haifa Center" isn't "Haifa"
        assertEquals("Haifa Center - HaShmona", labelName("2100", "2200", AppLanguage.English))
    }

    @Test
    fun `a single word after the city keeps the full name`() {
        assertEquals("חדרה - מערב", labelName("3100", "3900", AppLanguage.Hebrew))
    }

    @Test
    fun `a name without a separator on either side is the full name`() {
        assertEquals("נתניה", labelName("3300", "3310", AppLanguage.Hebrew))
        assertEquals("מודיעין - מרכז", labelName("400", "300", AppLanguage.Hebrew))
    }

    @Test
    fun `either dash separates, and the first one counts`() {
        assertEquals("Savidor Center", alternativeLabelName("Tel Aviv – Savidor Center", "Tel Aviv - HaShalom"))
        assertEquals("Merkaz - Central Station", alternativeLabelName("Tel Aviv - Merkaz - Central Station", "Tel Aviv - HaShalom"))
        // A hyphen inside a word isn't a separator
        assertEquals("Tel-Aviv Savidor Center", alternativeLabelName("Tel-Aviv Savidor Center", "Tel-Aviv - HaShalom"))
    }

    @Test
    fun `labels go on the replaced sides only`() {
        val name = { id: String -> stations[id]?.name(AppLanguage.Hebrew) }
        // Hadera West → HaShalom becomes Hadera West → Savidor
        assertEquals(AlternativeLabels(null, "סבידור מרכז"), alternativeLabels("3100", "4600", AlternativeStations("3100", "3700"), name))
        // HaShalom → Hadera West becomes Savidor → Hadera West
        assertEquals(AlternativeLabels("סבידור מרכז", null), alternativeLabels("4600", "3100", AlternativeStations("3700", "3100"), name))
        // HaShalom → Bat Galim becomes Savidor → HaShmona
        assertEquals(AlternativeLabels("סבידור מרכז", "מרכז השמונה"), alternativeLabels("4600", "2200", AlternativeStations("3700", "2100"), name))
    }

    @Test
    fun `an unknown open station gets no label, an unknown picked one the full name`() {
        val name = { id: String -> stations[id]?.name(AppLanguage.Hebrew) }
        assertEquals(AlternativeLabels(null, null), alternativeLabels("3100", "4600", AlternativeStations("3100", "9999"), name))
        assertEquals(AlternativeLabels(null, "תל אביב - סבידור מרכז"), alternativeLabels("3100", "9999", AlternativeStations("3100", "3700"), name))
    }
}

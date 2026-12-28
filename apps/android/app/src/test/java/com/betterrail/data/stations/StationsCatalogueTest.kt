package com.betterrail.data.stations

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class StationsCatalogueTest {
    @Test
    fun `a stations part reads with the photos the app ships`() {
        val read = StationsCatalogue.stations(PART, mapOf("tlv-center" to "tlv-center.jpg"))!!
        assertEquals(listOf("3700", "9000"), read.map { it.id })
        assertEquals("tlv-center.jpg", read[0].image)
        assertEquals("file:///android_asset/stations/tlv-center.jpg", read[0].imageUri)
        assertEquals(listOf("ארלוזרוב"), read[0].alias)
        assertEquals(32.083715, read[0].lat!!, 0.0)
        // A photo this build doesn't have
        assertNull(read[1].image)
        assertEquals("New Station", read[1].name(AppLanguage.English))
        assertEquals("New", read[1].shortName(AppLanguage.English))
    }

    @Test
    fun `a part that doesn't read or lists no station is not a list`() {
        assertNull(StationsCatalogue.stations("""{"stations":[]}""", emptyMap()))
        assertNull(StationsCatalogue.stations("""[{"id":"1"}]""", emptyMap()))
        assertNull(StationsCatalogue.stations("", emptyMap()))
    }

    private companion object {
        const val PART = """{"stations":[
            {"id":"3700","hebrew":"תל אביב - סבידור מרכז","english":"Tel Aviv - Savidor Center","russian":"Тель-Авив","arabic":"تل ابيب","image":"tlv-center","alias":["ארלוזרוב"],"lat":32.083715,"lon":34.798247},
            {"id":"9000","hebrew":"חדשה","english":"New Station","russian":"Новая","arabic":"جديدة","shortName":{"english":"New"},"image":"new-station","alias":[],"lat":32.0,"lon":35.0}
        ]}"""
    }
}

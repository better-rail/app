package com.betterrail.data.stations

import kotlinx.coroutines.test.runTest
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.IOException
import java.nio.file.Files

class StationsCatalogueTest {
    private val directory: File = Files.createTempDirectory("catalogue").toFile()
    private val server = MockWebServer()
    private val asked = mutableListOf<String>()
    private var manifest = ""
    private var stations: String? = PART

    init {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val path = request.path.orEmpty().removePrefix("/api/v1/")
                asked += path
                val body = if (path == "catalogue") manifest else stations
                return if (body == null) MockResponse().setResponseCode(404) else MockResponse().setBody(body)
            }
        }
    }

    @After
    fun tearDown() {
        server.shutdown()
        directory.deleteRecursively()
    }

    private fun cache(shipped: String? = "s1") = StationsCache(File(directory, "catalogue"), shipped)

    private fun refresher() = StationsRefresher(OkHttpClient(), server.url("/api/v1/").toString(), cache()) {
        StationsCatalogue.stations(it, emptyMap()) != null
    }

    private fun manifest(stations: String, schema: Int = 1) =
        """{"schemaVersion":$schema,"parts":{"stations":{"version":"$stations"},"lines":{"version":"l1"}}}"""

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
        assertNull(StationsCatalogue.manifest("<html>"))
        assertEquals("s2", StationsCatalogue.manifest(manifest("s2"))?.stations)
    }

    @Test
    fun `a download counts until the app ships another list`() {
        assertEquals("s1", cache().version())
        assertNull(cache().read())

        cache().store("s2", PART)
        assertEquals("s2", cache().version())
        assertEquals(PART, cache().read())

        // An app update ships its own list
        assertNull(cache(shipped = "s3").read())
        assertEquals("s3", cache(shipped = "s3").version())
        // A build without a manifest never prefers a download
        assertNull(cache(shipped = null).read())

        cache().drop()
        assertEquals("s1", cache().version())
        assertNull(cache().read())
    }

    @Test
    fun `refresh downloads the stations the server changed`() = runTest {
        manifest = manifest("s1")
        assertFalse(refresher().refresh())
        assertEquals(listOf("catalogue"), asked)

        manifest = manifest("s2")
        assertTrue(refresher().refresh())
        assertEquals(listOf("catalogue", "catalogue", "catalogue/stations?v=s2"), asked)
        assertEquals(PART, cache().read())

        // Up to date
        assertFalse(refresher().refresh())

        // The server is back on what the app ships: the download goes
        manifest = manifest("s1")
        assertTrue(refresher().refresh())
        assertNull(cache().read())
    }

    @Test
    fun `refresh leaves the list alone when it can't read the server's`() = runTest {
        manifest = manifest("s2", schema = 2)
        assertFalse(refresher().refresh())

        manifest = manifest("s2")
        stations = """{"stations":[]}"""
        assertFalse(refresher().refresh())
        assertEquals("s1", cache().version())

        stations = null
        assertThrows(IOException::class.java) { kotlinx.coroutines.runBlocking { refresher().refresh() } }
        assertEquals("s1", cache().version())
    }

    private companion object {
        const val PART = """{"stations":[
            {"id":"3700","hebrew":"תל אביב - סבידור מרכז","english":"Tel Aviv - Savidor Center","russian":"Тель-Авив","arabic":"تل ابيب","image":"tlv-center","alias":["ארלוזרוב"],"lat":32.083715,"lon":34.798247},
            {"id":"9000","hebrew":"חדשה","english":"New Station","russian":"Новая","arabic":"جديدة","shortName":{"english":"New"},"image":"new-station","alias":[],"lat":32.0,"lon":35.0}
        ]}"""
    }
}

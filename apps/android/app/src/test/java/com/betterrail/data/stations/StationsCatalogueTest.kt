package com.betterrail.data.stations

import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.io.IOException
import java.nio.file.Files

class StationsCatalogueTest {
    private val directory: File = Files.createTempDirectory("catalogue").toFile()
    private val server = MockWebServer()
    // What the app asked the server for, in order
    private val asked = mutableListOf<String>()
    private val client = OkHttpClient.Builder().addInterceptor { chain ->
        val url = chain.request().url
        asked += url.encodedPath.removePrefix("/api/v1/") + (url.encodedQuery?.let { "?$it" } ?: "")
        chain.proceed(chain.request())
    }.build()

    @Before
    fun setUp() {
        server.start()
    }

    @After
    fun tearDown() {
        server.close()
        directory.deleteRecursively()
    }

    /** The server's next answers, in order; null is a part it doesn't have. */
    private fun serve(vararg bodies: String?) {
        for (body in bodies) {
            server.enqueue(if (body == null) MockResponse.Builder().code(404).build() else MockResponse.Builder().code(200).body(body).build())
        }
    }

    private fun cache(shipped: String? = "s1") = StationsCache(File(directory, "catalogue"), shipped)

    private fun refresher() = StationsRefresher(client, server.url("/api/v1/").toString(), cache()) {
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
        serve(manifest("s1"))
        assertFalse(refresher().refresh())
        assertEquals(listOf("catalogue"), asked)

        serve(manifest("s2"), PART)
        assertTrue(refresher().refresh())
        assertEquals(listOf("catalogue", "catalogue", "catalogue/stations?v=s2"), asked)
        assertEquals(PART, cache().read())

        // Up to date
        serve(manifest("s2"))
        assertFalse(refresher().refresh())

        // The server is back on what the app ships: the download goes
        serve(manifest("s1"))
        assertTrue(refresher().refresh())
        assertNull(cache().read())
    }

    @Test
    fun `refresh leaves the list alone when it can't read the server's`() = runTest {
        serve(manifest("s2", schema = 2))
        assertFalse(refresher().refresh())
        assertEquals(listOf("catalogue"), asked)

        serve(manifest("s2"), """{"stations":[]}""")
        assertFalse(refresher().refresh())
        assertEquals("s1", cache().version())

        serve(manifest("s2"), null)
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

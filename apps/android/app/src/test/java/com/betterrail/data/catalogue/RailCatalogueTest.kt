package com.betterrail.data.catalogue

import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.io.IOException
import java.nio.file.Files

class RailCatalogueTest {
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

    private fun cache(part: CataloguePart, shipped: String?) = CataloguePartCache(File(directory, "catalogue"), part, shipped)

    private val stations get() = cache(CataloguePart.Stations, "s1")
    private val statusMap get() = cache(CataloguePart.StatusMap, "m1")

    private fun refresh(): Set<CataloguePart> = runBlocking {
        CatalogueRefresher(client, server.url("/api/v1/").toString(), listOf(stations, statusMap)) { _, text -> text != UNREADABLE }.refresh()
    }

    private fun manifest(stations: String = "s1", statusMap: String = "m1", schema: Int = 1) =
        """{"schemaVersion":$schema,"parts":{"stations":{"version":"$stations"},"lines":{"version":"l1"},"statusMap":{"version":"$statusMap"}}}"""

    @Test
    fun `a manifest names the parts by their versions`() {
        val manifest = CatalogueManifest.parse(manifest("s2", "m3"))!!
        assertEquals("s2", manifest.version(CataloguePart.Stations))
        assertEquals("m3", manifest.version(CataloguePart.StatusMap))
        assertNull(CatalogueManifest.parse("<html>"))
    }

    @Test
    fun `the app ships a manifest with every part it keeps`() {
        val shipped = CatalogueManifest.parse(File("src/main/assets/catalogue-manifest.json").readText())!!
        assertEquals(CatalogueManifest.SUPPORTED_SCHEMA, shipped.schemaVersion)
        for (part in CataloguePart.entries) assertEquals(part.key, 16, shipped.version(part)?.length)
    }

    @Test
    fun `a download counts until the app ships another version`() {
        assertEquals("s1", stations.version())
        assertNull(stations.read { it })

        stations.store("s2", "stations 2")
        assertEquals("s2", stations.version())
        assertEquals("stations 2", stations.read { it })
        // Each part has a version of its own
        assertEquals("m1", statusMap.version())
        assertNull(statusMap.read { it })

        // An app update ships its own list
        assertNull(cache(CataloguePart.Stations, "s3").read { it })
        assertEquals("s3", cache(CataloguePart.Stations, "s3").version())
        // A build without a manifest never prefers a download
        assertNull(cache(CataloguePart.Stations, null).read { it })

        stations.drop()
        assertEquals("s1", stations.version())
        assertNull(stations.read { it })
    }

    @Test
    fun `refresh downloads the parts the server changed`() {
        serve(manifest())
        assertEquals(emptySet<CataloguePart>(), refresh())
        assertEquals(listOf("catalogue"), asked)

        asked.clear()
        serve(manifest(statusMap = "m2"), "map 2")
        assertEquals(setOf(CataloguePart.StatusMap), refresh())
        assertEquals(listOf("catalogue", "catalogue/statusMap?v=m2"), asked)
        assertEquals("map 2", statusMap.read { it })
        assertNull(stations.read { it })

        // Up to date
        serve(manifest(statusMap = "m2"))
        assertEquals(emptySet<CataloguePart>(), refresh())

        // The server is back on the map the app ships, whose download goes, and has other stations
        serve(manifest(stations = "s2"), "stations 2")
        assertEquals(setOf(CataloguePart.Stations, CataloguePart.StatusMap), refresh())
        assertEquals("stations 2", stations.read { it })
        assertNull(statusMap.read { it })
    }

    @Test
    fun `refresh leaves what it can't read alone`() {
        serve(manifest("s2", "m2", schema = 2))
        assertEquals(emptySet<CataloguePart>(), refresh())
        assertEquals(listOf("catalogue"), asked)

        // One part doesn't read: the other still lands
        serve(manifest("s2", "m2"), "stations 2", UNREADABLE)
        assertEquals(setOf(CataloguePart.Stations), refresh())
        assertEquals("m1", statusMap.version())

        // A server from before the part
        serve("""{"schemaVersion":1,"parts":{"stations":{"version":"s2"}}}""")
        assertEquals(emptySet<CataloguePart>(), refresh())
    }

    @Test
    fun `the map isn't taken without the stations it names`() {
        serve(manifest("s2", "m2"), UNREADABLE)
        assertEquals(emptySet<CataloguePart>(), refresh())
        assertEquals(listOf("catalogue", "catalogue/stations?v=s2"), asked)
        assertEquals("s1", stations.version())
        assertEquals("m1", statusMap.version())
    }

    @Test
    fun `a download that no longer reads is asked for again`() {
        serve(manifest(statusMap = "m2"), "map 2")
        refresh()
        assertNull(statusMap.read { null as String? })
        assertEquals("m1", statusMap.version())

        serve(manifest(statusMap = "m2"), "map 2")
        assertEquals(setOf(CataloguePart.StatusMap), refresh())
        assertEquals("map 2", statusMap.read { it })
    }

    @Test
    fun `a part that couldn't be written doesn't hide the one that was`() {
        // In the way of the map's file
        val obstacle = File(directory, "catalogue/statusMap.json/obstacle").apply { mkdirs() }
        serve(manifest("s2", "m2"), "stations 2", "map 2")
        assertTrue(CataloguePart.Stations in refresh())
        assertEquals("stations 2", stations.read { it })
        assertEquals("m1", statusMap.version())

        obstacle.parentFile!!.deleteRecursively()
        serve(manifest("s2", "m2"), "map 2")
        assertEquals(setOf(CataloguePart.StatusMap), refresh())
        assertEquals("map 2", statusMap.read { it })
    }

    @Test
    fun `a download that fails halfway leaves every part as it was`() {
        serve(manifest("s2", "m2"), "stations 2", null)
        assertThrows(IOException::class.java) { refresh() }
        assertEquals("s1", stations.version())
        assertEquals("m1", statusMap.version())
    }

    private companion object {
        const val UNREADABLE = "unreadable"
    }
}

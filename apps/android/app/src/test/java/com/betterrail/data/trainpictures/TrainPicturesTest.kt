package com.betterrail.data.trainpictures

import kotlinx.coroutines.runBlocking
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Before
import org.junit.Test
import java.io.File
import java.io.IOException
import java.nio.file.Files

class TrainPicturesTest {
    private val directory: File = Files.createTempDirectory("trains").toFile()
    private val files = mutableMapOf<String, String>()
    private val asked = mutableListOf<String>()
    private val server = MockWebServer().apply {
        dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val name = request.url.pathSegments.last()
                asked += name
                return files[name]?.let { MockResponse.Builder().body(it).build() } ?: MockResponse.Builder().code(404).build()
            }
        }
    }

    @Before
    fun setUp() = server.start()

    @After
    fun tearDown() {
        server.close()
        directory.deleteRecursively()
    }

    private val folder get() = TrainPictureFolder(File(directory, "trains"), OkHttpClient(), server.url("/trains/").toString())

    /** Puts the cars on the server, each with a picture named by its contents */
    private fun publish(vararg cars: Pair<String, String>) {
        files["v1.json"] = cars.joinToString(",", """{"pictures":{""", "}}") { (name, version) ->
            """"$name":{"ahead":0.5,"width":27.1,"left":"$name-left.$version.webp","right":"$name-right.$version.webp"}"""
        }
        for ((name, version) in cars) for (way in listOf("left", "right")) files["$name-$way.$version.webp"] = "$name $way $version"
    }

    private fun refresh(vararg names: String, runsLeft: Boolean = true) = runBlocking { folder.refresh(names.toSet(), runsLeft) }

    private fun pictures(runsLeft: Boolean = true) = folder.pictures(runsLeft).mapValues { it.value.file.readText() }

    private fun downloads() = asked.filter { it != "v1.json" }.also { asked.clear() }

    @Test
    fun `downloads the cars this build draws, for the way the train runs`() {
        publish("cab" to "a", "coach" to "a", "tram" to "a")
        assertEquals(emptyMap<String, String>(), pictures())

        refresh("cab", "coach")
        assertEquals(mapOf("cab" to "cab left a", "coach" to "coach left a"), pictures())
        assertEquals(TrainPicture(File(directory, "trains/cab-left.a.webp"), ahead = 0.5f, width = 27.1f), folder.pictures(runsLeft = true)["cab"])
        assertEquals(emptyMap<String, String>(), pictures(runsLeft = false))

        refresh("cab", "coach", runsLeft = false)
        assertEquals(mapOf("cab" to "cab right a", "coach" to "coach right a"), pictures(runsLeft = false))
        assertEquals(2, pictures().size)
        assertEquals(listOf("cab-left.a.webp", "coach-left.a.webp", "cab-right.a.webp", "coach-right.a.webp"), downloads())
    }

    @Test
    fun `downloads only what changed, and keeps the replaced file for a screen that has it open`() {
        publish("cab" to "a", "coach" to "a")
        refresh("cab", "coach")
        val old = folder.pictures(runsLeft = true).getValue("cab").file
        downloads()

        publish("cab" to "b", "coach" to "a")
        refresh("cab", "coach")
        assertEquals(listOf("cab-left.b.webp"), downloads())
        assertEquals("cab left b", pictures()["cab"])
        assertEquals("cab left a", old.readText())

        refresh("cab", "coach")
        assertEquals(emptyList<String>(), downloads())
        assertEquals(false, old.exists())
        assertEquals(2, pictures().size)
    }

    @Test
    fun `keeps the pictures it has until all the new ones are here, and goes on from there`() {
        publish("cab" to "a", "coach" to "a")
        refresh("cab", "coach")
        publish("cab" to "b", "coach" to "b")
        files -= "coach-left.b.webp"
        downloads()

        assertThrows(IOException::class.java) { refresh("cab", "coach") }
        assertEquals(mapOf("cab" to "cab left a", "coach" to "coach left a"), pictures())

        publish("cab" to "b", "coach" to "b")
        refresh("cab", "coach")
        assertEquals(mapOf("cab" to "cab left b", "coach" to "coach left b"), pictures())
        assertEquals(listOf("cab-left.b.webp", "coach-left.b.webp", "coach-left.b.webp"), downloads())
    }

    @Test
    fun `an answer that isn't the list changes nothing`() {
        publish("cab" to "a")
        refresh("cab")
        files["v1.json"] = "<html>"
        assertThrows(IOException::class.java) { refresh("cab") }
        assertEquals(mapOf("cab" to "cab left a"), pictures())
        assertNull(TrainPictureList.parse("<html>"))
    }
}

package com.betterrail.data.trainpictures

import com.betterrail.data.pictures.pictureHash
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

    /** Another one each time, as after the app starts again */
    private val folder get() = TrainPictureFolder(File(directory, "trains"), OkHttpClient(), server.url("/trains/").toString())

    private fun file(name: String, way: String, version: String) = "$name-$way.${pictureHash("$name $way $version".toByteArray())}.webp"

    /** Puts the cars on the server, each with a picture that is its name, way and version */
    private fun publish(vararg cars: Pair<String, String>) {
        files["v1.json"] = cars.joinToString(",", """{"pictures":{""", "}}") { (name, version) ->
            """"$name":{"ahead":0.5,"width":27.1,"left":"${file(name, "left", version)}","right":"${file(name, "right", version)}"}"""
        }
        for ((name, version) in cars) for (way in listOf("left", "right")) files[file(name, way, version)] = "$name $way $version"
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
        assertEquals(TrainPicture(File(directory, "trains/${file("cab", "left", "a")}"), ahead = 0.5f, width = 27.1f), folder.pictures(runsLeft = true)["cab"])
        assertEquals(emptyMap<String, String>(), pictures(runsLeft = false))

        refresh("cab", "coach", runsLeft = false)
        assertEquals(mapOf("cab" to "cab right a", "coach" to "coach right a"), pictures(runsLeft = false))
        assertEquals(2, pictures().size)
        assertEquals(listOf(file("cab", "left", "a"), file("coach", "left", "a"), file("cab", "right", "a"), file("coach", "right", "a")), downloads())
    }

    @Test
    fun `downloads only what changed, and keeps the replaced file for a screen that has it open`() {
        publish("cab" to "a", "coach" to "a")
        refresh("cab", "coach")
        val open = folder
        val old = open.pictures(runsLeft = true).getValue("cab").file
        downloads()

        for (version in listOf("b", "c")) {
            publish("cab" to version, "coach" to "a")
            runBlocking { open.refresh(setOf("cab", "coach"), runsLeft = true) }
            assertEquals(listOf(file("cab", "left", version)), downloads())
            assertEquals("cab left $version", pictures()["cab"])
            assertEquals("cab left a", old.readText())
        }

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
        files -= file("coach", "left", "b")
        downloads()

        assertThrows(IOException::class.java) { refresh("cab", "coach") }
        assertEquals(mapOf("cab" to "cab left a", "coach" to "coach left a"), pictures())

        publish("cab" to "b", "coach" to "b")
        refresh("cab", "coach")
        assertEquals(mapOf("cab" to "cab left b", "coach" to "coach left b"), pictures())
        assertEquals(listOf(file("cab", "left", "b"), file("coach", "left", "b"), file("coach", "left", "b")), downloads())
    }

    @Test
    fun `a picture that came broken is asked for again`() {
        publish("cab" to "a")
        files[file("cab", "left", "a")] = "<html>"
        assertThrows(IOException::class.java) { refresh("cab") }
        assertEquals(emptyMap<String, String>(), pictures())

        publish("cab" to "a")
        refresh("cab")
        assertEquals(mapOf("cab" to "cab left a"), pictures())
    }

    @Test
    fun `the hash is the one the pictures are published with`() = assertEquals("ba7816bf8f01", pictureHash("abc".toByteArray()))

    @Test
    fun `a newer list leaves the pictures of the other way as they are`() {
        publish("cab" to "a")
        refresh("cab", runsLeft = true)
        refresh("cab", runsLeft = false)
        publish("cab" to "b")
        refresh("cab", runsLeft = true)
        assertEquals(mapOf("cab" to "cab left b"), pictures())
        assertEquals(mapOf("cab" to "cab right a"), pictures(runsLeft = false))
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

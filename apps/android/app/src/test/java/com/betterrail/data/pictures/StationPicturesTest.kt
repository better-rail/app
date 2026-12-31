package com.betterrail.data.pictures

import kotlinx.coroutines.runBlocking
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Before
import org.junit.Test
import java.io.File
import java.io.IOException
import java.nio.file.Files

/** What it shares with the trains' is in TrainPicturesTest */
class StationPicturesTest {
    private val directory: File = Files.createTempDirectory("stations").toFile()
    private val files = mutableMapOf<String, String>()
    private val server = MockWebServer().apply {
        dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest) =
                files[request.url.pathSegments.last()]?.let { MockResponse.Builder().body(it).build() } ?: MockResponse.Builder().code(404).build()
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
    private val folder get() = StationPictureFolder(directory, OkHttpClient(), server.url("/stations/").toString())

    private fun file(name: String, version: String) = "$name.${pictureHash("$name $version".toByteArray())}.webp"

    private fun publish(vararg pictures: Pair<String, String>) {
        files["v1.json"] = pictures.joinToString(",", """{"pictures":{""", """},"covers":{"hall":{"corners":[[32.07,34.79]]}}}""") { (name, version) -> """"$name":"${file(name, version)}"""" }
        for ((name, version) in pictures) files[file(name, version)] = "$name $version"
    }

    private fun refresh(vararg names: String) = runBlocking { folder.refresh(names.toSet()) }

    private fun pictures() = folder.pictures().mapValues { it.value.readText() }

    @Test
    fun `downloads the ones this build draws, and again when they change`() {
        publish("hall" to "a", "hall-closed" to "a", "tower" to "a")
        assertEquals(emptyMap<String, String>(), pictures())
        refresh("hall", "hall-closed")
        assertEquals(mapOf("hall" to "hall a", "hall-closed" to "hall-closed a"), pictures())

        publish("hall" to "b", "hall-closed" to "a", "tower" to "a")
        refresh("hall", "hall-closed")
        assertEquals(mapOf("hall" to "hall b", "hall-closed" to "hall-closed a"), pictures())
    }

    @Test
    fun `keeps the ones it has until all the new ones are here`() {
        publish("hall" to "a", "hall-closed" to "a")
        refresh("hall", "hall-closed")
        publish("hall" to "b", "hall-closed" to "b")
        files -= file("hall-closed", "b")
        assertThrows(IOException::class.java) { refresh("hall", "hall-closed") }
        assertEquals(mapOf("hall" to "hall a", "hall-closed" to "hall-closed a"), pictures())
    }

    @Test
    fun `an answer that isn't the list changes nothing`() {
        publish("hall" to "a")
        refresh("hall")
        files["v1.json"] = "<html>"
        assertThrows(IOException::class.java) { refresh("hall") }
        assertEquals(mapOf("hall" to "hall a"), pictures())
    }
}

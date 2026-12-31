package com.betterrail.data.pictures

import android.content.Context
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import java.io.File
import java.io.IOException
import javax.inject.Inject
import javax.inject.Singleton

/** The downloaded pictures of the stations' buildings, by name. */
class StationPictureFolder(directory: File, client: OkHttpClient, baseUrl: String) {
    /** The files on the server */
    @Serializable
    private class Contents(val pictures: Map<String, String>)

    private val folder = PictureFolder(directory, client, baseUrl, mapOf(PictureFolder.LIST to { parse(it)?.values.orEmpty() }))

    fun pictures(): Map<String, File> = buildMap {
        for ((name, file) in folder.list(PictureFolder.LIST)?.let(::parse).orEmpty()) folder.file(file)?.let { put(name, it) }
    }

    /** Downloads the ones of [names] that the server changed or that aren't here yet, all or none */
    suspend fun refresh(names: Set<String>) = folder.refresh(PictureFolder.LIST) { text ->
        (parse(text) ?: throw IOException("The stations' pictures don't read")).filterKeys(names::contains).values
    }

    private fun parse(text: String) = runCatching { json.decodeFromString<Contents>(text).pictures }.getOrNull()

    private companion object {
        val json = Json { ignoreUnknownKeys = true }
    }
}

/**
 * The pictures of the stations' buildings, which the app downloads instead of shipping them. A station without its pictures yet shows
 * as one the app has no model of.
 */
@Singleton
class StationPictures @Inject constructor(@ApplicationContext context: Context, client: dagger.Lazy<OkHttpClient>) {
    private val folder by lazy { StationPictureFolder(File(context.filesDir, "stations"), client.get(), "https://assets.better-rail.co.il/stations/") }
    private val checks = PictureChecks<Unit>()
    private val lock = Any()
    private var held: Map<String, File>? = null

    /** The downloaded ones, by name. Doesn't follow a download: a map keeps what it went to its station with. */
    fun current(): Map<String, File> = synchronized(lock) { held ?: folder.pictures().also { held = it } }

    /** Downloads the ones of [names] that are missing or changed */
    suspend fun refresh(names: Set<String>) {
        // Read here, before a map needs them
        withContext(Dispatchers.IO) { current() }
        checks.check(Unit) {
            folder.refresh(names)
            val pictures = withContext(Dispatchers.IO) { folder.pictures() }
            synchronized(lock) { held = pictures }
        }
    }
}

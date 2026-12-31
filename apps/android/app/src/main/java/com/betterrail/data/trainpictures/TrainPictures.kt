package com.betterrail.data.trainpictures

import android.content.Context
import com.betterrail.data.pictures.PictureChecks
import com.betterrail.data.pictures.PictureFolder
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

/** A downloaded picture of a train's car: its file, what sticks out [ahead] of the car's front end and its [width], in metres. */
data class TrainPicture(val file: File, val ahead: Float, val width: Float)

/** The pictures on the server, by name. A file's name has its hash, so it never changes. */
@Serializable
data class TrainPictureList(val pictures: Map<String, Picture>) {
    /** One for a train that runs left and one for right, as mirroring would flip the lettering */
    @Serializable
    data class Picture(val ahead: Float, val width: Float, val left: String, val right: String) {
        fun file(runsLeft: Boolean) = if (runsLeft) left else right
    }

    companion object {
        private val json = Json { ignoreUnknownKeys = true }

        fun parse(text: String): TrainPictureList? = runCatching { json.decodeFromString<TrainPictureList>(text) }.getOrNull()
    }
}

/**
 * The downloaded pictures, with the list they were downloaded by: one for each way the train runs, as the other way's pictures may be
 * of an older list.
 */
class TrainPictureFolder(directory: File, client: OkHttpClient, baseUrl: String) {
    private val folder = PictureFolder(
        directory, client, baseUrl,
        listOf(true, false).associate { runsLeft -> list(runsLeft) to { text -> TrainPictureList.parse(text)?.pictures?.values.orEmpty().map { it.file(runsLeft) } } },
    )

    private fun list(runsLeft: Boolean) = if (runsLeft) "left.json" else "right.json"

    /** The ones that are here, by name */
    fun pictures(runsLeft: Boolean): Map<String, TrainPicture> = buildMap {
        for ((name, picture) in folder.list(list(runsLeft))?.let(TrainPictureList::parse)?.pictures.orEmpty()) {
            folder.file(picture.file(runsLeft))?.let { put(name, TrainPicture(it, picture.ahead, picture.width)) }
        }
    }

    /** Downloads the ones of [names] that the server changed or that aren't here yet, all or none */
    suspend fun refresh(names: Set<String>, runsLeft: Boolean) = folder.refresh(list(runsLeft)) { text ->
        val list = TrainPictureList.parse(text) ?: throw IOException("The trains' pictures don't read")
        list.pictures.filterKeys(names::contains).values.map { it.file(runsLeft) }
    }
}

/**
 * The pictures of the trains, which the app downloads instead of shipping them. A train without its pictures yet shows as one the
 * app has no picture of.
 */
@Singleton
class TrainPictures @Inject constructor(@ApplicationContext context: Context, client: dagger.Lazy<OkHttpClient>) {
    private val folder by lazy { TrainPictureFolder(File(context.filesDir, "trains"), client.get(), BASE_URL) }
    private val checks = PictureChecks<Boolean>()

    // By the way the train runs, which follows the language
    private val held = mutableMapOf<Boolean, Map<String, TrainPicture>>()

    /** The downloaded ones, by name. Doesn't follow a download: a screen that is open keeps what it opened with. */
    fun current(runsLeft: Boolean): Map<String, TrainPicture> = synchronized(held) { held.getOrPut(runsLeft) { folder.pictures(runsLeft) } }

    /** Downloads the ones of [names] that are missing or changed. Offline, or with nothing new, they stay as they are. */
    suspend fun refresh(names: Set<String>, runsLeft: Boolean) {
        // Read here, before a trip needs them
        withContext(Dispatchers.IO) { current(runsLeft) }
        checks.check(runsLeft) {
            folder.refresh(names, runsLeft)
            val pictures = withContext(Dispatchers.IO) { folder.pictures(runsLeft) }
            synchronized(held) { held[runsLeft] = pictures }
        }
    }

    private companion object {
        const val BASE_URL = "https://assets.better-rail.co.il/trains/"
    }
}

package com.betterrail.data.trainpictures

import android.content.Context
import android.os.SystemClock
import android.util.Log
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import javax.inject.Inject
import javax.inject.Singleton

/** A downloaded picture of a train's car: its file, what sticks out [ahead] of the car's front end and its [width], in metres. */
data class TrainPicture(val file: File, val ahead: Float, val width: Float)

/** The pictures on the server, by name. A file's name has its [pictureHash], so it never changes. */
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
 * The downloaded pictures in a folder of the app's files, with the list they were downloaded by: one for each way the train runs, as
 * the other way's pictures may be of an older list.
 */
class TrainPictureFolder(private val directory: File, private val client: OkHttpClient, private val baseUrl: String) {
    // Every file in use since the app started: a screen may still draw from the ones replaced since
    private val used = mutableSetOf<String>()

    private fun listFile(runsLeft: Boolean) = File(directory, if (runsLeft) "left.json" else "right.json")

    private fun list(runsLeft: Boolean) = runCatching { listFile(runsLeft).readText() }.getOrNull()?.let(TrainPictureList::parse)

    /** The ones that are here, by name */
    fun pictures(runsLeft: Boolean): Map<String, TrainPicture> = buildMap {
        for ((name, picture) in list(runsLeft)?.pictures.orEmpty()) {
            val file = File(directory, picture.file(runsLeft))
            if (file.isDownloaded) put(name, TrainPicture(file, picture.ahead, picture.width))
        }
    }

    /**
     * Downloads the ones of [names] that the server changed or that aren't here yet. The new list counts once all of its files are
     * here; until then the pictures stay as they are, and a download that was cut short goes on from the file it got to.
     */
    suspend fun refresh(names: Set<String>, runsLeft: Boolean) = withContext(Dispatchers.IO) {
        val text = get(LIST)
        val list = TrainPictureList.parse(text.decodeToString()) ?: throw IOException("$LIST doesn't read")
        directory.mkdirs()
        markUsed()
        for (picture in list.pictures.filterKeys(names::contains).values) {
            val name = picture.file(runsLeft)
            if (File(directory, name).isDownloaded) continue
            val content = get(name)
            if (".${pictureHash(content)}." !in name) throw IOException("$name came broken")
            write(name, content)
        }
        write(listFile(runsLeft).name, text)
        markUsed()
        directory.listFiles()?.forEach { if (it.name !in used) it.delete() }
    }

    private fun markUsed() {
        for (runsLeft in listOf(true, false)) {
            used += listFile(runsLeft).name
            list(runsLeft)?.pictures?.values?.mapTo(used) { it.file(runsLeft) }
        }
    }

    private val File.isDownloaded get() = isFile && length() > 0

    private fun write(name: String, content: ByteArray) {
        val pending = File(directory, "$name.tmp")
        pending.writeBytes(content)
        if (!pending.renameTo(File(directory, name))) throw IOException("Couldn't write $name")
    }

    private fun get(path: String): ByteArray =
        client.newCall(Request.Builder().url(baseUrl + path).build()).execute().use { response ->
            if (!response.isSuccessful) throw IOException("GET $path: HTTP ${response.code}")
            response.body.bytes()
        }

    private companion object {
        /** The shape of the list this build reads; another one gets a file of its own */
        const val LIST = "v1.json"
    }
}

/** The start of its SHA-256, as `pictures/publish.py` in the train-models repo has it */
internal fun pictureHash(content: ByteArray) = MessageDigest.getInstance("SHA-256").digest(content).take(6).joinToString("") { "%02x".format(it) }

/**
 * The pictures of the trains, which the app downloads instead of shipping them. A train without its pictures yet shows as one the
 * app has no picture of.
 */
@Singleton
class TrainPictures @Inject constructor(@ApplicationContext context: Context, client: dagger.Lazy<OkHttpClient>) {
    private val folder by lazy { TrainPictureFolder(File(context.filesDir, "trains"), client.get(), BASE_URL) }
    private val refreshing = Mutex()

    // By the way the train runs, which follows the language
    private val held = mutableMapOf<Boolean, Map<String, TrainPicture>>()
    private val checkedAt = mutableMapOf<Boolean, Long>()

    /** The downloaded ones, by name. Doesn't follow a download: a screen that is open keeps what it opened with. */
    fun current(runsLeft: Boolean): Map<String, TrainPicture> = synchronized(held) { held.getOrPut(runsLeft) { folder.pictures(runsLeft) } }

    /** Downloads the ones of [names] that are missing or changed. Offline, or with nothing new, they stay as they are. */
    suspend fun refresh(names: Set<String>, runsLeft: Boolean) = refreshing.withLock {
        // Read here, before a trip needs them
        withContext(Dispatchers.IO) { current(runsLeft) }
        val checked = checkedAt[runsLeft]
        if (checked != null && SystemClock.elapsedRealtime() - checked < CHECK_EVERY_MS) return@withLock
        try {
            folder.refresh(names, runsLeft)
            val pictures = withContext(Dispatchers.IO) { folder.pictures(runsLeft) }
            synchronized(held) { held[runsLeft] = pictures }
            checkedAt[runsLeft] = SystemClock.elapsedRealtime()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.i("BetterRail", "Train pictures not refreshed: ${e.message}")
        }
    }

    private companion object {
        const val BASE_URL = "https://assets.better-rail.co.il/trains/"
        const val CHECK_EVERY_MS = 6 * 60 * 60_000L
    }
}

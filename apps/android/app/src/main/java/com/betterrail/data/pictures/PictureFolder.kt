package com.betterrail.data.pictures

import android.os.SystemClock
import android.util.Log
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.IOException
import java.security.MessageDigest

/**
 * Pictures the app downloads instead of shipping them, in a folder of its files, with the lists they were downloaded by. A picture's
 * name has its [pictureHash], so it never changes.
 *
 * @param lists the names it keeps the server's list under, each with how to read from it which files are in use
 */
class PictureFolder(
    private val directory: File, private val client: OkHttpClient, private val baseUrl: String, private val lists: Map<String, (text: String) -> Collection<String>>,
) {
    // Every file in use since the app started: a screen may still draw from the ones replaced since
    private val used = mutableSetOf<String>()

    /** The list the pictures were last downloaded by */
    fun list(name: String): String? = runCatching { File(directory, name).readText() }.getOrNull()

    /** A picture that is here */
    fun file(name: String): File? = File(directory, name).takeIf { it.isDownloaded }

    /**
     * Downloads the server's list and, of the files in it, the ones that are [wanted] and aren't here yet. The new list counts once all
     * of them are here; until then the pictures stay as they are, and a download that was cut short goes on from the file it got to.
     */
    suspend fun refresh(list: String, wanted: (text: String) -> Collection<String>) = withContext(Dispatchers.IO) {
        val text = get(LIST)
        val names = wanted(text.decodeToString())
        directory.mkdirs()
        markUsed()
        for (name in names) {
            if (File(directory, name).isDownloaded) continue
            val content = get(name)
            if (".${pictureHash(content)}." !in name) throw IOException("$name came broken")
            write(name, content)
        }
        write(list, text)
        markUsed()
        directory.listFiles()?.forEach { if (it.name !in used) it.delete() }
    }

    private fun markUsed() {
        for ((name, files) in lists) {
            used += name
            list(name)?.let { used += files(it) }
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

    companion object {
        /** The shape of the list this build reads; another one gets a file of its own */
        const val LIST = "v1.json"
    }
}

/** The start of its SHA-256, as `pictures/r2.py` in the train-models repo has it */
internal fun pictureHash(content: ByteArray) = MessageDigest.getInstance("SHA-256").digest(content).take(6).joinToString("") { "%02x".format(it) }

/** Looks for new pictures one at a time, and not soon after a look that went well. Offline, or with nothing new, they stay as they are. */
internal class PictureChecks<Key> {
    private val looking = Mutex()
    private val checkedAt = mutableMapOf<Key, Long>()

    suspend fun check(key: Key, look: suspend () -> Unit) = looking.withLock {
        val checked = checkedAt[key]
        if (checked != null && SystemClock.elapsedRealtime() - checked < CHECK_EVERY_MS) return@withLock
        try {
            look()
            checkedAt[key] = SystemClock.elapsedRealtime()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.i("BetterRail", "Pictures not refreshed: ${e.message}")
        }
    }

    private companion object {
        const val CHECK_EVERY_MS = 6 * 60 * 60_000L
    }
}

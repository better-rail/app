package com.betterrail.data.stations

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File

/**
 * The stations of the railway catalogue (`packages/catalogue`), which the server serves so a new or renamed station
 * needs no release of the app: `GET catalogue` lists the parts' versions and `GET catalogue/stations` is the list.
 * The app ships the list it was built with (assets/stations.json) and keeps a newer one it downloaded.
 *
 * The catalogue also has the lines and the tracks, which this app doesn't download yet: the route map draws the tracks
 * the app ships (assets/railway-network.json).
 */
object StationsCatalogue {
    /** The shape of the parts this build reads; a server that moved on answers with a higher number */
    const val SUPPORTED_SCHEMA = 1

    @Serializable
    data class Manifest(val schemaVersion: Int, val parts: Map<String, Part> = emptyMap()) {
        @Serializable
        data class Part(val version: String)

        val stations: String? get() = parts["stations"]?.version
    }

    @Serializable
    private data class StationsPart(val stations: List<Station>)

    private val json = Json { ignoreUnknownKeys = true }

    fun manifest(text: String): Manifest? = runCatching { json.decodeFromString<Manifest>(text) }.getOrNull()

    /**
     * The stations of a downloaded part; null for one that doesn't read or lists none, which must not replace the list
     * in use. The catalogue names a station's photo without its extension: [photos] gives the file the app ships for
     * it, and a station whose photo this build doesn't have shows none.
     */
    fun stations(text: String, photos: Map<String, String>): List<Station>? =
        runCatching { json.decodeFromString<StationsPart>(text).stations }.getOrNull()
            ?.takeIf { it.isNotEmpty() }
            ?.map { station -> station.copy(image = station.image?.let(photos::get)) }
}

/**
 * The downloaded stations, in a folder of the app's files. The download counts while the app ships the list it was
 * downloaded over: after an update the shipped list is no older, so it is used until the server is asked again.
 */
class StationsCache(private val directory: File, private val shippedVersion: String?) {
    private val part get() = File(directory, "stations.json")
    private val versionFile get() = File(directory, "stations.version")

    /** The downloaded list's version, when it counts */
    private fun heldVersion(): String? {
        val shipped = shippedVersion ?: return null
        val lines = runCatching { versionFile.readLines() }.getOrNull() ?: return null
        return lines.firstOrNull()?.takeIf { lines.getOrNull(1) == shipped && part.isFile }
    }

    /** The version in use: the downloaded list's, else the shipped one's */
    fun version(): String? = heldVersion() ?: shippedVersion

    fun shippedVersion(): String? = shippedVersion

    fun read(): String? = heldVersion()?.let { runCatching { part.readText() }.getOrNull() }

    fun store(version: String, text: String) {
        directory.mkdirs()
        // The version goes last: a write that was cut short leaves the list as it was
        versionFile.delete()
        write(part, text)
        write(versionFile, "$version\n${shippedVersion.orEmpty()}")
    }

    /** The shipped list is current again */
    fun drop() {
        versionFile.delete()
        part.delete()
    }

    private fun write(file: File, text: String) {
        val pending = File(directory, "${file.name}.tmp")
        pending.writeText(text)
        if (!pending.renameTo(file)) {
            file.delete()
            check(pending.renameTo(file)) { "Couldn't write ${file.name}" }
        }
    }
}

/** Brings the downloaded stations up to the server's. */
class StationsRefresher(
    private val client: OkHttpClient,
    private val baseUrl: String,
    private val cache: StationsCache,
    private val reads: (String) -> Boolean,
) {
    /** Whether the list in use changed. Throws when the server can't be reached. */
    suspend fun refresh(): Boolean = withContext(Dispatchers.IO) {
        val manifest = StationsCatalogue.manifest(get("catalogue")) ?: return@withContext false
        if (manifest.schemaVersion > StationsCatalogue.SUPPORTED_SCHEMA) return@withContext false
        val version = manifest.stations ?: return@withContext false
        if (version == cache.version()) return@withContext false
        if (version == cache.shippedVersion()) {
            cache.drop()
            return@withContext true
        }
        val text = get("catalogue/stations?v=$version")
        if (!reads(text)) return@withContext false
        cache.store(version, text)
        true
    }

    private fun get(path: String): String =
        client.newCall(Request.Builder().url(baseUrl.trimEnd('/') + "/" + path).header("Accept", "application/json").build()).execute().use { response ->
            if (!response.isSuccessful) throw java.io.IOException("GET $path: HTTP ${response.code}")
            response.body?.string() ?: throw java.io.IOException("GET $path: no body")
        }
}

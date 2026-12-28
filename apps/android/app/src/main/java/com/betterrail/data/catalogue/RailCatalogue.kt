package com.betterrail.data.catalogue

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.IOException

/**
 * A part of the railway catalogue (`packages/catalogue`) this app keeps up to date: it ships each one and downloads a
 * newer one when the server has it, so a change to the railway's stations or lines needs no release of the app. [key]
 * is the part's name on the server and of its file here.
 *
 * The catalogue also has the tracks, which this app doesn't download yet: the route map draws the ones it ships
 * (assets/railway-network.json).
 */
enum class CataloguePart(val key: String) {
    Stations("stations"),

    /** The lines, their service patterns and the Service Status map: one part, so the map never draws other lines */
    StatusMap("statusMap"),
}

/** The parts' versions: the server's (`GET catalogue`), or the ones this build ships (assets/catalogue-manifest.json). */
@Serializable
data class CatalogueManifest(val schemaVersion: Int, val parts: Map<String, Part> = emptyMap()) {
    @Serializable
    data class Part(val version: String)

    fun version(part: CataloguePart): String? = parts[part.key]?.version

    companion object {
        /** The shape of the parts this build reads; a server that moved on answers with a higher number */
        const val SUPPORTED_SCHEMA = 1

        private val json = Json { ignoreUnknownKeys = true }

        fun parse(text: String): CatalogueManifest? = runCatching { json.decodeFromString<CatalogueManifest>(text) }.getOrNull()
    }
}

/**
 * A downloaded part, in a folder of the app's files. The download counts while the app ships the part it was
 * downloaded over: after an update the shipped part is no older, so it is used until the server is asked again.
 */
class CataloguePartCache(private val directory: File, val part: CataloguePart, private val shippedVersion: String?) {
    private val file get() = File(directory, "${part.key}.json")
    private val versionFile get() = File(directory, "${part.key}.version")

    /** The downloaded part's version, when it counts */
    private fun heldVersion(): String? {
        val shipped = shippedVersion ?: return null
        val lines = runCatching { versionFile.readLines() }.getOrNull() ?: return null
        return lines.firstOrNull()?.takeIf { lines.getOrNull(1) == shipped && file.isFile }
    }

    /** The version in use: the downloaded part's, else the shipped one's */
    fun version(): String? = heldVersion() ?: shippedVersion

    fun shippedVersion(): String? = shippedVersion

    fun read(): String? = heldVersion()?.let { runCatching { file.readText() }.getOrNull() }

    fun store(version: String, text: String) {
        directory.mkdirs()
        // The version goes last: a write that was cut short leaves the shipped part in use
        versionFile.delete()
        write(file, text)
        write(versionFile, "$version\n${shippedVersion.orEmpty()}")
    }

    /** The shipped part is current again */
    fun drop() {
        versionFile.delete()
        file.delete()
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

/**
 * Brings the downloaded parts up to the server's. The ones that changed are all downloaded before any is put in use:
 * the lines name stations, so a download that fails halfway must not leave one part without the other.
 */
class CatalogueRefresher(
    private val client: OkHttpClient,
    private val baseUrl: String,
    private val caches: List<CataloguePartCache>,
    /** Whether a downloaded part reads. One that doesn't is left as it is. */
    private val reads: (CataloguePart, String) -> Boolean,
) {
    private class Download(val cache: CataloguePartCache, val version: String, val text: String)

    /** The parts in use that changed. Throws when the server can't be reached. */
    suspend fun refresh(): Set<CataloguePart> = withContext(Dispatchers.IO) {
        val manifest = CatalogueManifest.parse(get("catalogue")) ?: return@withContext emptySet()
        if (manifest.schemaVersion > CatalogueManifest.SUPPORTED_SCHEMA) return@withContext emptySet()

        val downloads = mutableListOf<Download>()
        val dropped = mutableListOf<CataloguePartCache>()
        for (cache in caches) {
            // A server from before the part leaves it alone
            val version = manifest.version(cache.part) ?: continue
            if (version == cache.version()) continue
            if (version == cache.shippedVersion()) {
                dropped += cache
                continue
            }
            val text = get("catalogue/${cache.part.key}?v=$version")
            if (reads(cache.part, text)) downloads += Download(cache, version, text)
        }
        for (download in downloads) download.cache.store(download.version, download.text)
        for (cache in dropped) cache.drop()
        (downloads.map { it.cache.part } + dropped.map { it.part }).toSet()
    }

    private fun get(path: String): String =
        client.newCall(Request.Builder().url(baseUrl.trimEnd('/') + "/" + path).header("Accept", "application/json").build()).execute().use { response ->
            if (!response.isSuccessful) throw IOException("GET $path: HTTP ${response.code}")
            response.body?.string() ?: throw IOException("GET $path: no body")
        }
}

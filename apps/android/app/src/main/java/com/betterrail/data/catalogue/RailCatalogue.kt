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
 * is the part's name on the server and of its file here. In order: a part leans on the ones before it (the lines name
 * stations).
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

    /** The downloaded part as [parse] reads it; one that no longer reads goes, so the next refresh asks for it again */
    fun <T : Any> read(parse: (String) -> T?): T? {
        heldVersion() ?: return null
        val part = runCatching { file.readText() }.getOrNull()?.let(parse)
        if (part == null) drop()
        return part
    }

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
            if (!pending.renameTo(file)) throw IOException("Couldn't write ${file.name}")
        }
    }
}

/**
 * Brings the downloaded parts up to the server's. The ones that changed are all downloaded before any is put in use:
 * a download that fails halfway must not leave the lines without the stations they name.
 */
class CatalogueRefresher(
    private val client: OkHttpClient,
    private val baseUrl: String,
    private val caches: List<CataloguePartCache>,
    /** Whether a downloaded part reads. One that doesn't is left as it is, with the parts that lean on it. */
    private val reads: (CataloguePart, String) -> Boolean,
) {
    private class Download(val cache: CataloguePartCache, val version: String, val text: String)

    /** The parts whose files changed, to be read again. Throws when the server can't be reached. */
    suspend fun refresh(): Set<CataloguePart> = withContext(Dispatchers.IO) {
        val manifest = CatalogueManifest.parse(get("catalogue")) ?: return@withContext emptySet()
        if (manifest.schemaVersion > CatalogueManifest.SUPPORTED_SCHEMA) return@withContext emptySet()

        val downloads = mutableListOf<Download>()
        val dropped = mutableListOf<CataloguePartCache>()
        for (cache in caches.sortedBy { it.part }) {
            // A server from before the part leaves it alone
            val version = manifest.version(cache.part) ?: continue
            if (version == cache.version()) continue
            if (version == cache.shippedVersion()) {
                dropped += cache
                continue
            }
            val text = get("catalogue/${cache.part.key}?v=$version")
            if (!reads(cache.part, text)) break
            downloads += Download(cache, version, text)
        }
        val changed = mutableSetOf<CataloguePart>()
        try {
            for (download in downloads) {
                changed += download.cache.part
                download.cache.store(download.version, download.text)
            }
            for (cache in dropped) {
                changed += cache.part
                cache.drop()
            }
        } catch (e: IOException) {
            // A full disk, say. What was written so far is still told, so the app reads what its files now hold; the
            // rest is asked for again by the next refresh
        }
        changed
    }

    private fun get(path: String): String =
        client.newCall(Request.Builder().url(baseUrl.trimEnd('/') + "/" + path).header("Accept", "application/json").build()).execute().use { response ->
            if (!response.isSuccessful) throw IOException("GET $path: HTTP ${response.code}")
            response.body?.string() ?: throw IOException("GET $path: no body")
        }
}

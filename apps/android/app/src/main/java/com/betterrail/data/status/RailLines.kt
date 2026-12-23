package com.betterrail.data.status

import android.content.Context
import android.util.Log
import com.betterrail.data.stations.AppLanguage
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNames
import java.io.FileNotFoundException
import javax.inject.Inject
import javax.inject.Singleton

/**
 * Sunday–Thursday, Friday–Saturday, or the small hours after a weekday: the timetable, and so the map, differs
 * between them (RN rail-service-patterns.ts). Declared in the order the status screens offer them.
 */
@Serializable
enum class DayType(val key: String) {
    @SerialName("weekday") Weekday("weekday"),
    @SerialName("weekend") Weekend("weekend"),
    @SerialName("night") Night("night"),
}

val DAY_TYPES: List<DayType> = DayType.entries

@Serializable
data class RailLineNames(val he: String = "", val en: String = "", val ru: String = "", val ar: String = "") {
    fun forLanguage(language: AppLanguage): String = when (language) {
        AppLanguage.Hebrew -> he
        AppLanguage.English -> en
        AppLanguage.Russian -> ru
        AppLanguage.Arabic -> ar
    }.ifEmpty { en.ifEmpty { he } }
}

/** A line of the catalogue (RN rail-lines.ts `RailLine`). */
@OptIn(ExperimentalSerializationApi::class)
@Serializable
data class RailLine(
    val id: String,
    /** The number shown in the line's badge (the catalogue id is not always the public number) */
    val badge: String = id,
    /** "#RRGGBB" */
    val color: String = "#8E8E93",
    val textColor: String = "#FFFFFF",
    /** "solid" or "outline" */
    val badgeStyle: String = "solid",
    // TODO(rail-lines.json): RN calls it `name`; the export may call it `names`, so both are read
    @JsonNames("names") val name: RailLineNames = RailLineNames(),
    /** Ordered corridor, first terminus to last */
    val stationIds: List<String> = emptyList(),
)

/** Where a line calls, runs through or ends short of its terminus. */
@Serializable
data class LineStation(val lineId: String, val stationId: String)

@Serializable
data class ServicePattern(
    /** The lines that run at all */
    val lines: List<String> = emptyList(),
    /** Stations a fifth or more of a line's passing trains run through */
    val irregular: List<LineStation> = emptyList(),
    /** Stations short of a line's ends where a tenth or more of its trains terminate */
    val terminals: List<LineStation> = emptyList(),
    /** Stations the line runs through without calling at all */
    val skipped: List<LineStation> = emptyList(),
)

/** The part of `rail-lines.json` wave 1 reads: the catalogue and the service patterns per day type. */
@Serializable
private data class RailLinesFile(
    val lines: List<RailLine> = emptyList(),
    /** By retired line id: the lines that took over from it, first choice first */
    val retired: Map<String, List<String>> = emptyMap(),
    /** By day type key; strings, so a day type a newer export adds doesn't fail the file */
    val servicePatterns: Map<String, ServicePattern> = emptyMap(),
)

/**
 * The line catalogue and the timetable's service patterns, from `packages/rail-lines` (generated into assets), and
 * the network map from the same file, read the first time it's asked for (off the main thread by the status screen's
 * warm-up).
 */
class RailLines(
    val lines: List<RailLine>,
    private val patterns: Map<String, ServicePattern>,
    private val source: String? = null,
    private val retired: Map<String, List<String>> = emptyMap(),
) {
    private val byId = lines.associateBy { it.id }

    val ids: List<String> get() = lines.map { it.id }

    fun line(id: String?): RailLine? = id?.let(byId::get)

    /**
     * The line an id stands for today (iOS `LineCatalogue.lineInForce`): itself, or the first line that took over from
     * it once it was retired. A link or a push that names a line the railway has since replaced still opens a line.
     */
    fun lineInForce(id: String): RailLine? {
        val seen = HashSet<String>()
        fun follow(id: String): RailLine? {
            byId[id]?.let { return it }
            if (!seen.add(id)) return null
            for (successor in retired[id].orEmpty()) follow(successor)?.let { return it }
            return null
        }
        return follow(id)
    }

    fun pattern(dayType: DayType): ServicePattern = patterns[dayType.key] ?: ServicePattern()

    /** The map's model per day type; null without the asset or when it has no map. */
    val map: RailMapData? by lazy {
        source?.let {
            try {
                RailMapData.parse(it)
            } catch (e: IllegalArgumentException) {
                null
            } catch (e: NoSuchElementException) {
                null
            }
        }
    }

    companion object {
        private val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }

        val Empty = RailLines(emptyList(), emptyMap())

        fun parse(text: String): RailLines {
            val file = json.decodeFromString(RailLinesFile.serializer(), text)
            return RailLines(file.lines, file.servicePatterns, text, file.retired)
        }
    }
}

@Singleton
class RailLinesRepository @Inject constructor(@ApplicationContext private val context: Context) {
    /** Read once, on first use. Until the generator ships the asset, an empty catalogue: the server's echo stands in. */
    val catalog: RailLines by lazy {
        try {
            context.assets.open(ASSET).use { RailLines.parse(it.readBytes().decodeToString()) }
        } catch (e: FileNotFoundException) {
            // TODO(rail-lines.json): the asset lands with the shared package; the screens fall back to the echo meanwhile
            Log.w("RailLines", "No $ASSET in this build")
            RailLines.Empty
        }
    }

    private companion object {
        const val ASSET = "rail-lines.json"
    }
}

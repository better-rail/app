package com.betterrail.ui.status

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.status.DayType
import com.betterrail.data.status.Disruption
import com.betterrail.data.status.DisruptionSection
import com.betterrail.data.status.LineStatus
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.dayTypeForLine
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.R
import androidx.compose.ui.res.stringResource

/** Edges of the map covered by other UI (a translucent header, a sheet): the initial and focused views keep clear of them. */
data class RailMapInsets(val top: Dp = 0.dp, val bottom: Dp = 0.dp)

/**
 * The network map (RN components/rail-map/rail-map.tsx `RailMap`), taking the same inputs.
 * TODO(wave 2): draw the map from rail-lines.json's `maps` model; this placeholder only holds its place.
 */
@Composable
fun RailMap(
    /** Live status: flags the stations of every disrupted stretch on the map */
    status: List<LineStatus>?,
    /** Whose timetable to draw (which lines run, where they call and end); today's when null */
    dayType: DayType? = null,
    /** Draw this line in colour and everything else in grey, and scroll and zoom the view to it */
    selectedLineId: String? = null,
    /** Called with the tapped line, or null when tapping empty ground */
    onSelectLine: ((String?) -> Unit)? = null,
    /** With [selectedLineId]: frame this stretch of the line, and a station past each end, instead of the whole line */
    focusSection: DisruptionSection? = null,
    /**
     * With [focusSection]: the name for an arrow at the top and bottom of the view, where the line goes on past the
     * frame. Called with the stations past that end, nearest first, and those in the frame; no arrow for null.
     */
    sectionExitLabel: ((beyond: List<String>, framed: List<String>) -> String?)? = null,
    /** Ring this station's marker, and scroll and zoom the view to it */
    selectedStationId: String? = null,
    /** Called with the tapped station: its marker, or its name */
    onSelectStation: ((String) -> Unit)? = null,
    insets: RailMapInsets = RailMapInsets(),
    /** False for a still picture: no panning, zooming or tapping */
    interactive: Boolean = true,
    modifier: Modifier = Modifier,
) {
    val colors = BetterRailTheme.colors
    Box(
        modifier.clip(RoundedCornerShape(12.dp)).background(colors.inputPlaceholderBackground).clearAndSetSemantics { },
        contentAlignment = Alignment.Center,
    ) {
        Text(
            stringResource(R.string.serviceStatus_title),
            style = BetterRailTheme.skin.label(13f),
            color = colors.dim,
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(16.dp),
        )
    }
}

/**
 * The height a picture of [section] on [lineId] needs at [width], within [bounds] (RN `railMapSectionHeight`).
 * TODO(wave 2): from the map model's frame of the stretch; a fixed share of the width until then.
 */
fun railMapSectionHeight(dayType: DayType, lineId: String, section: DisruptionSection, width: Dp, bounds: ClosedRange<Dp>): Dp =
    (width * 0.6f).coerceIn(bounds.start, bounds.endInclusive)

/** The picture's height bounds: a short stretch still gets its names, a long one stays a picture on a card. */
private val MAP_HEIGHT = 170.dp..560.dp

/** The big cities an arrow off the picture names, by their stations. */
private val CITY_STATIONS = mapOf(
    "3600" to R.string.serviceStatus_cities_telAviv,
    "3700" to R.string.serviceStatus_cities_telAviv,
    "4600" to R.string.serviceStatus_cities_telAviv,
    "4900" to R.string.serviceStatus_cities_telAviv,
    "2100" to R.string.serviceStatus_cities_haifa,
    "2200" to R.string.serviceStatus_cities_haifa,
    "2300" to R.string.serviceStatus_cities_haifa,
    "680" to R.string.serviceStatus_cities_jerusalem,
    "7300" to R.string.serviceStatus_cities_beerSheva,
    "7320" to R.string.serviceStatus_cities_beerSheva,
)

/** End stations of the network an arrow names by their own name: Nahariya, Karmiel, Ashkelon. */
private val END_STATIONS = setOf("1600", "1840", "5900")

/**
 * Where the line goes past the picture: the nearest big city or end station along it, else where the line ends. A
 * city already in the picture is passed over, so a stretch in Haifa points beyond Haifa (RN disruption-map.tsx).
 */
fun disruptionExitLabel(beyond: List<String>, framed: List<String>, cityName: (Int) -> String, stationName: (String) -> String): String? {
    val framedCities = framed.mapNotNull(CITY_STATIONS::get).toSet()
    for (id in beyond) {
        val city = CITY_STATIONS[id]
        if (city != null && city !in framedCities) return cityName(city)
        if (id in END_STATIONS) return stationName(id)
    }
    return beyond.lastOrNull()?.let(stationName)
}

/**
 * Where a disruption is, as a still picture: the network map framed on the stretch it names (RN disruption-map.tsx).
 * Nothing when the disruption names no stretch, or the line isn't in the catalogue.
 */
@Composable
fun DisruptionMap(lineId: String, disruption: Disruption, rail: RailLines, stations: StationsRepository, texts: StatusTexts) {
    val line = rail.line(lineId) ?: return
    val section = disruption.section ?: return
    val dayType = rail.dayTypeForLine(line.id, IsraelTime.now())
    val cityName = { id: Int -> texts.string(id) }
    BoxWithConstraints(Modifier.fillMaxWidth().padding(top = 8.dp)) {
        val height = railMapSectionHeight(dayType, line.id, section, maxWidth, MAP_HEIGHT)
        RailMap(
            // Only this disruption is drawn: the map gets a status with this line, and this alone on it
            status = listOf(LineStatus(lineId = line.id, disruptions = listOf(disruption))),
            dayType = dayType,
            selectedLineId = line.id,
            focusSection = section,
            sectionExitLabel = { beyond, framed -> disruptionExitLabel(beyond, framed, cityName, texts::stationName) },
            interactive = false,
            modifier = Modifier.fillMaxWidth().height(height),
        )
    }
}

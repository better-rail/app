package com.betterrail.ui.status

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil3.compose.AsyncImage
import com.betterrail.R
import com.betterrail.data.status.Disruption
import com.betterrail.data.status.OpenBadge
import com.betterrail.data.status.OpenState
import com.betterrail.data.status.StationEntrance
import com.betterrail.data.status.StationHours
import com.betterrail.data.status.StationHoursKind
import com.betterrail.data.status.StationInfo
import com.betterrail.data.status.StationNotice
import com.betterrail.data.status.StationStatusKind
import com.betterrail.data.status.WallClock
import com.betterrail.data.status.dayRangeLabel
import com.betterrail.data.status.hoursOfKind
import com.betterrail.data.status.openBadgeOf
import com.betterrail.data.status.stationOpenState
import com.betterrail.ui.ExternalActions
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.theme.BetterRailTheme
import kotlinx.coroutines.launch
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

/** The card's sections the header's pills and bell scroll to. */
private enum class StationSection { Disruptions, Entrances, Alerts }

private val HEADER_HEIGHT = 200.dp
private val PHOTO_HEIGHT = 180.dp..300.dp

/**
 * A station's card, like a place card in a maps app (RN station-screen.tsx): its photo with its name and how it is
 * doing over it, then what is wrong there, its notifications, its entrances with their hours, and the rest of its page.
 * Opened from a line's stations, a station on a route, and a tapped station alert.
 */
@Composable
fun StationScreen(stationId: String, onClose: () -> Unit, notifications: NotificationsViewModel = hiltViewModel()) {
    val viewModel = hiltViewModel<StationCardViewModel, StationCardViewModel.Factory>(key = "station-$stationId", creationCallback = { it.create(stationId) })
    val language = currentLanguage()
    LaunchedEffect(language) { viewModel.setLocale(language.code) }
    val ui by viewModel.ui.collectAsStateWithLifecycle()
    val settings by notifications.settings.collectAsStateWithLifecycle()
    val texts = rememberStatusTexts(viewModel.stations, viewModel.rail)
    val alert = rememberStationAlert(stationId, "station_card", settings?.stationAlerts.orEmpty(), notifications)
    val scroll = rememberScrollState()
    val scope = rememberCoroutineScope()
    // Where the sections start within the details, and where the details start within the scrolled content
    val sectionTops = remember { mutableStateMapOf<StationSection, Int>() }
    var detailsTop by remember { mutableIntStateOf(0) }
    val showSection = { section: StationSection -> sectionTops[section]?.let { scope.launch { scroll.animateScrollTo(detailsTop + it) } }; Unit }
    val station = viewModel.stations[stationId] ?: return
    val colors = BetterRailTheme.colors

    Column(Modifier.fillMaxSize().background(colors.background).verticalScroll(scroll)) {
        StationHeader(
            name = texts.stationName(stationId),
            imageUri = station.imageUri,
            ui = ui,
            followed = alert.alert != null,
            texts = texts,
            onClose = onClose,
            onShowAlerts = { showSection(StationSection.Alerts) },
            // The status pill goes to what is wrong at the station, when anything is; the open pill to its entrances
            onShowStatus = { showSection(StationSection.Disruptions) },
            onShowOpen = { showSection(StationSection.Entrances) },
        )
        Column(
            Modifier.onGloballyPositioned { detailsTop = it.positionInParent().y.toInt() }.padding(16.dp).navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            val track = { section: StationSection -> Modifier.onGloballyPositioned { sectionTops[section] = it.positionInParent().y.toInt() } }
            StationDetails(stationId, ui, texts, alert, viewModel, track)
        }
    }
}

@Composable
private fun StationDetails(
    stationId: String,
    ui: StationCardUi,
    texts: StatusTexts,
    alert: StationAlertActions,
    viewModel: StationCardViewModel,
    track: (StationSection) -> Modifier,
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val context = LocalContext.current
    val info = ui.info
    val station = viewModel.stations[stationId]
    val name = texts.stationName(stationId)
    /** The line a disruption of the station's is on, for the picture of where it is */
    val lineOf = { d: Disruption -> ui.snapshot?.lines?.firstOrNull { line -> line.disruptions.any { it.id == d.id } }?.lineId }

    info?.closed?.let { closed ->
        Column(
            Modifier.fillMaxWidth().clip(CardShape).border(1.dp, colors.destroy, CardShape).background(colors.secondaryBackground).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text(stringResource(R.string.serviceStatus_station_stationClosed), style = skin.label(17f, FontWeight.Bold), color = colors.destroy)
            closed.until?.let { until ->
                val date = runCatching { LocalDate.parse(until.take(10)) }.getOrNull()
                if (date != null) {
                    val label = date.format(DateTimeFormatter.ofPattern("EEE, d MMM", Locale.forLanguageTag(texts.language.code)))
                    Text(stringResource(R.string.serviceStatus_station_stationClosedUntil, label), style = skin.label(15f), color = colors.text)
                }
            }
            closed.text?.let { Text(it, style = skin.label(15f), color = colors.text) }
        }
    }

    if (ui.status.disruptions.isNotEmpty()) {
        Section(stringResource(R.string.serviceStatus_station_disruptions), track(StationSection.Disruptions)) {
            ui.status.disruptions.forEach { DisruptionCard(it, lineOf(it), viewModel.rail, viewModel.stations, texts) }
        }
    }

    if (info != null && info.notices.isNotEmpty()) {
        Section(stringResource(R.string.serviceStatus_station_notices)) { info.notices.forEach { NoticeCard(it) } }
    }

    Section(stringResource(R.string.stationAlerts_cardTitle), track(StationSection.Alerts)) {
        StationAlertsCard(stationId, alert, viewModel.rail, texts)
    }

    if (ui.infoLoading && info == null) {
        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { LoadingIndicator(Modifier.size(40.dp), color = colors.dim) }
    }
    if (ui.infoError && info == null) {
        Text(stringResource(R.string.serviceStatus_station_infoUnavailable), style = skin.label(15f), color = colors.label)
    }

    if (info != null && info.entrances.isNotEmpty()) {
        Section(stringResource(R.string.serviceStatus_station_entrances), track(StationSection.Entrances)) {
            info.entrances.forEach { EntranceCard(it, ui.clock, texts) }
        }
    }

    val lat = station?.lat
    val lon = station?.lon
    if (lat != null && lon != null) {
        // RN's Android has no map box either: the way into the maps app is a link
        Section(stringResource(R.string.serviceStatus_station_location)) {
            LinkRow(stringResource(R.string.serviceStatus_station_openInMaps)) { ExternalActions.openInMaps(context, lat, lon, name) }
        }
    }

    if (info != null) {
        Information(info)
        if (info.link.isNotEmpty()) Section(null) { LinkRow(stringResource(R.string.serviceStatus_station_moreInfo)) { ExternalActions.openLink(context, info.link) } }
    }
}

@Composable
private fun Section(title: String?, modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (title != null) {
            Text(title, style = BetterRailTheme.skin.label(19f, FontWeight.Bold), color = BetterRailTheme.colors.text, modifier = Modifier.semantics { heading() })
        }
        content()
    }
}

/** A notice from the station's page. Its date is left off: the page keeps it from the notice's first posting, long stale. */
@Composable
private fun NoticeCard(notice: StationNotice) {
    val colors = BetterRailTheme.colors
    Column(Modifier.fillMaxWidth().clip(CardShape).background(colors.secondaryBackground).padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        if (notice.header.isNotEmpty()) Text(notice.header, style = BetterRailTheme.skin.label(16f, FontWeight.SemiBold), color = colors.text)
        if (notice.content.isNotEmpty()) Text(notice.content, style = BetterRailTheme.skin.label(15f), color = colors.text)
    }
}

/** Parking, as label/value rows. */
@Composable
private fun Information(info: StationInfo) {
    val rows = listOf(
        R.string.serviceStatus_station_parking to info.parking.car,
        R.string.serviceStatus_station_parkingCost to info.parking.carCost,
        R.string.serviceStatus_station_bikeParking to info.parking.bike,
        R.string.serviceStatus_station_bikeParkingCost to info.parking.bikeCost,
    ).mapNotNull { (label, value) -> value?.takeIf { it.isNotEmpty() }?.let { label to it } }
    if (rows.isEmpty()) return
    val colors = BetterRailTheme.colors
    Section(stringResource(R.string.serviceStatus_station_information)) {
        Column(Modifier.fillMaxWidth().clip(CardShape).background(colors.secondaryBackground)) {
            rows.forEachIndexed { index, (label, value) ->
                if (index > 0) RowSeparator()
                Row(Modifier.fillMaxWidth().padding(16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(stringResource(label), style = BetterRailTheme.skin.label(14f), color = colors.label, modifier = Modifier.weight(1f))
                    Text(value, style = BetterRailTheme.skin.label(14f), color = colors.text, modifier = Modifier.weight(1f))
                }
            }
        }
    }
}

@Composable
private fun LinkRow(label: String, onClick: () -> Unit) {
    val colors = BetterRailTheme.colors
    Box(Modifier.fillMaxWidth().clip(CardShape).background(colors.secondaryBackground).clickable(role = Role.Button, onClick = onClick).padding(16.dp)) {
        Text(label, style = BetterRailTheme.skin.label(16f, FontWeight.SemiBold), color = colors.link)
    }
}

/**
 * One entrance (RN entrance-card.tsx): whether it is open and until when, the gates' hours with today's row picked
 * out, so a "Closed" on another day's row doesn't read as now, and what is there. The ticket office's and the
 * customer-service desk's hours are left off.
 */
@Composable
private fun EntranceCard(entrance: StationEntrance, clock: WallClock, texts: StatusTexts) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val rows = hoursOfKind(entrance, StationHoursKind.Entrance)
    val state = stationOpenState(listOf(entrance), clock)
    val badge = openBadgeOf(state, clock)
    Column(Modifier.fillMaxWidth().clip(CardShape).background(colors.secondaryBackground).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(entrance.name, style = skin.label(16f, FontWeight.SemiBold), color = colors.text, modifier = Modifier.weight(1f))
            badge?.let { OpenBadgeLabel(it, openBadgeText(it, texts.openStateDetail(state, clock.day))) }
        }
        entrance.address?.takeIf { it != entrance.name }?.let { Text(it, style = skin.label(14f), color = colors.label) }
        if (rows.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                rows.forEach { row ->
                    val today = clock.day in row.days
                    val style = skin.label(14f, if (today) FontWeight.SemiBold else FontWeight.Normal)
                    val color = if (today) colors.text else colors.label
                    Row(Modifier.fillMaxWidth()) {
                        Text(dayRangeLabel(row.days, texts::dayName), style = style, color = color, modifier = Modifier.weight(1f))
                        Text(hoursLabel(row), style = style, color = color)
                    }
                }
            }
        }
        entrance.inactiveElevators?.let {
            Text("${stringResource(R.string.serviceStatus_station_elevatorsOut)}: $it", style = skin.label(14f), color = colors.destroy)
        }
        if (entrance.services.isNotEmpty()) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                entrance.services.forEach { service ->
                    Text(
                        service,
                        style = skin.label(13f),
                        color = colors.text,
                        modifier = Modifier.clip(RoundedCornerShape(8.dp)).background(colors.tertiaryBackground).padding(horizontal = 8.dp, vertical = 4.dp),
                    )
                }
            }
        }
    }
}

/** Open (green), closing soon (orange) or closed (red), as a dot and a few words. */
@Composable
private fun OpenBadgeLabel(badge: OpenBadge, text: String) {
    val level = when (badge) {
        OpenBadge.Open -> com.betterrail.data.status.ServiceStatusLevel.GoodService
        OpenBadge.ClosingSoon -> com.betterrail.data.status.ServiceStatusLevel.MinorDelays
        OpenBadge.Closed -> com.betterrail.data.status.ServiceStatusLevel.SevereDelays
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.widthIn(max = 200.dp)) {
        Box(Modifier.size(8.dp).clip(CircleShape).background(levelColor(level)))
        Text(text, style = BetterRailTheme.skin.label(13f, FontWeight.SemiBold), color = levelInk(level), maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** "Open until 22:30", "Closing soon", "Closed · opens 05:00", or the badge's word alone. */
@Composable
private fun openBadgeText(badge: OpenBadge, detail: String?): String {
    val word = stringResource(
        when (badge) {
            OpenBadge.Open -> R.string.serviceStatus_station_openNow
            OpenBadge.ClosingSoon -> R.string.serviceStatus_station_closingSoon
            OpenBadge.Closed -> R.string.serviceStatus_station_closedNow
        },
    )
    val open = stringResource(R.string.serviceStatus_station_open)
    return when {
        detail == null -> word
        badge == OpenBadge.Open -> "$open $detail"
        badge == OpenBadge.Closed -> "$word · $detail"
        else -> word
    }
}

/** "05:00–22:30" (kept left-to-right in a right-to-left sentence), "24 hours", or "Closed", with the page's note. */
@Composable
private fun hoursLabel(row: StationHours): String {
    val label = when {
        row.allDay -> stringResource(R.string.serviceStatus_station_allDay)
        row.closed -> stringResource(R.string.serviceStatus_station_closed)
        else -> "\u2066${row.opens}–${row.closes}\u2069"
    }
    return row.note?.let { "$label · $it" } ?: label
}

// --- The header ---------------------------------------------------------------------------------------------

private val GREEN_DOT = Color(0xFF4CD964)
private val GREY_DOT = Color(0xFFAEAEB2)

/**
 * The top of a station's card (RN station-header.tsx): the station's photo across the screen, its name over it, and
 * two pills saying how it is doing and whether it is open. The bell (lit while the station is followed) and the
 * close button float over the photo's top corner. Without a photo, the same layout on the page's own colour.
 */
@Composable
private fun StationHeader(
    name: String,
    imageUri: String?,
    ui: StationCardUi,
    followed: Boolean,
    texts: StatusTexts,
    onClose: () -> Unit,
    onShowAlerts: () -> Unit,
    onShowStatus: () -> Unit,
    onShowOpen: () -> Unit,
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val overPhoto = imageUri != null
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        // The photos are about 3:2; the header keeps the photo's shape within reason
        val height = if (overPhoto) (maxWidth * (2f / 3f)).coerceIn(PHOTO_HEIGHT.start, PHOTO_HEIGHT.endInclusive) else HEADER_HEIGHT
        Box(Modifier.fillMaxWidth().height(height)) {
            if (imageUri != null) {
                AsyncImage(imageUri, null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.05f), Color.Black.copy(alpha = 0.7f)))))
            }
            Row(
                Modifier.align(Alignment.TopEnd).windowInsetsPadding(WindowInsets.statusBars).padding(12.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                RoundButton(stringResource(R.string.stationAlerts_cardTitle), selected = followed, overPhoto = overPhoto, onClick = onShowAlerts) {
                    Icon(
                        if (followed) Icons.Filled.Notifications else Icons.Outlined.Notifications,
                        contentDescription = null,
                        tint = if (followed || overPhoto) Color.White else colors.text,
                        modifier = Modifier.size(20.dp),
                    )
                }
                RoundButton(stringResource(R.string.common_close), overPhoto = overPhoto, onClick = onClose) {
                    Icon(Icons.Filled.Close, contentDescription = null, tint = if (overPhoto) Color.White else colors.text, modifier = Modifier.size(22.dp))
                }
            }
            Column(Modifier.align(Alignment.BottomStart).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(
                    name,
                    style = skin.heading(28f),
                    color = if (overPhoto) Color.White else colors.text,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.semantics { heading() },
                )
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    StatusPill(ui, texts, overPhoto, onShowStatus)
                    OpenPill(ui.openState, ui.clock.day, texts, overPhoto, onShowOpen)
                }
            }
        }
    }
}

@Composable
private fun RoundButton(label: String, selected: Boolean = false, overPhoto: Boolean, onClick: () -> Unit, content: @Composable () -> Unit) {
    val colors = BetterRailTheme.colors
    val background = when {
        selected -> Color(0xFF0A84FF)
        overPhoto -> Color.Black.copy(alpha = 0.45f)
        else -> colors.secondaryBackground
    }
    Box(
        Modifier.size(40.dp).clip(CircleShape).background(background)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = label; this.selected = selected },
        contentAlignment = Alignment.Center,
    ) { content() }
}

/** A dot in a colour and a few words, on a translucent pill. [heading] is read out before the words, not drawn. */
@Composable
private fun Pill(heading: String, dot: Color, text: String, overPhoto: Boolean, onClick: () -> Unit) {
    val colors = BetterRailTheme.colors
    Row(
        Modifier.heightIn(min = 32.dp).clip(RoundedCornerShape(16.dp))
            .background(if (overPhoto) Color.Black.copy(alpha = 0.4f) else colors.secondaryBackground)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics(mergeDescendants = true) { contentDescription = "$heading: $text" }
            .padding(horizontal = 12.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Box(Modifier.size(8.dp).clip(CircleShape).background(dot))
        Text(text, style = BetterRailTheme.skin.label(14f, FontWeight.SemiBold), color = if (overPhoto) Color.White else colors.text, maxLines = 1)
    }
}

/** How the station is doing: "Good service", "Delays · Minor delays", "Closed". */
@Composable
private fun StatusPill(ui: StationCardUi, texts: StatusTexts, overPhoto: Boolean, onClick: () -> Unit) {
    val kind = ui.kind
    // On the darkened photo the brighter (dark-mode) colour reads best
    val dot = if (kind == null) GREY_DOT else stationKindColor(kind, overPhoto || BetterRailTheme.colors.isDark)
    val label = kind?.let(texts::stationKindLabel) ?: "…"
    val level = ui.status.level
    val detail = if ((kind == StationStatusKind.Delays || kind == StationStatusKind.Cancellations) && level != null) texts.levelLabel(level) else null
    Pill(stringResource(R.string.serviceStatus_station_status), dot, detail?.let { "$label · $it" } ?: label, overPhoto, onClick)
}

/** Open or closed, and until or from when. */
@Composable
private fun OpenPill(state: OpenState?, today: Int, texts: StatusTexts, overPhoto: Boolean, onClick: () -> Unit) {
    val heading = stringResource(R.string.serviceStatus_station_openNow)
    if (state == null || state == OpenState.Unknown) {
        Pill(heading, GREY_DOT, if (state == null) "…" else "–", overPhoto, onClick)
        return
    }
    val open = state is OpenState.Open
    val word = stringResource(if (open) R.string.serviceStatus_station_open else R.string.serviceStatus_station_closedNow)
    val detail = texts.openStateDetail(state, today)
    Pill(heading, if (open) GREEN_DOT else GREY_DOT, detail?.let { "$word · $it" } ?: word, overPhoto, onClick)
}

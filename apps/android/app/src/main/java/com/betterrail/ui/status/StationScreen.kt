package com.betterrail.ui.status

import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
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
import androidx.compose.foundation.layout.width
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import com.betterrail.data.status.StationLineStatus
import com.betterrail.data.telemetry.Analytics
import com.betterrail.ui.components.LoadingIndicator
import com.betterrail.ui.rememberHaptics
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil3.compose.AsyncImage
import com.betterrail.R
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.status.Disruption
import com.betterrail.data.status.OpenBadge
import com.betterrail.data.status.OpenState
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.ServiceStatusLevel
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
import com.betterrail.data.status.stationUpdates
import com.betterrail.ui.ExternalActions
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.navigation.RouteStationsKey
import com.betterrail.ui.theme.BetterRailTheme
import kotlinx.coroutines.launch
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

/** The card's sections the header's pills and bell scroll to. */
private enum class StationSection { Disruptions, Entrances, Alerts }

private val HEADER_HEIGHT = 204.dp
private val PHOTO_HEIGHT = 210.dp..300.dp

/**
 * A station's card, like a place card in a maps app (RN station-screen.tsx): its photo with its name and how it is
 * doing over it, then what is wrong there, its notifications, its entrances with their hours, and the rest of its page.
 * Opened from a line's stations, a station on a route, and a tapped station alert. On the sheet over the status map, that map is on it.
 */
@Composable
fun StationScreen(
    stationId: String,
    onClose: () -> Unit,
    onOpenLine: (String) -> Unit,
    onOpenTrain: (lineId: String, trainNumber: Int) -> Unit,
    onOpenUpdate: (String) -> Unit,
    /** The switch to another station floats over the card's foot, which its content ends clear of */
    hasSwitch: Boolean = false,
    notifications: NotificationsViewModel = hiltViewModel(),
) {
    val viewModel = hiltViewModel<StationCardViewModel, StationCardViewModel.Factory>(key = "station-$stationId", creationCallback = { it.create(stationId) })
    val language = currentLanguage()
    LaunchedEffect(language) { viewModel.setLocale(language.code) }
    val rail by viewModel.rail.collectAsStateWithLifecycle()
    val ui by viewModel.ui.collectAsStateWithLifecycle()
    val settings by notifications.settings.collectAsStateWithLifecycle()
    val texts = rememberStatusTexts(viewModel.stations, rail)
    val alert = rememberStationAlert(stationId, "station_card", settings?.stationAlerts.orEmpty(), notifications)
    val bellAlert = rememberStationAlert(stationId, "station_bell", settings?.stationAlerts.orEmpty(), notifications)
    var showAlertSheet by rememberSaveable { mutableStateOf(false) }
    val scroll = rememberScrollState()
    val scope = rememberCoroutineScope()
    // Where the sections start within the details, and where the details start within the scrolled content
    val sectionTops = remember { mutableStateMapOf<StationSection, Int>() }
    var detailsTop by remember { mutableIntStateOf(0) }
    val topBarOffsetPx = with(LocalDensity.current) { 72.dp.toPx().toInt() }
    val sheet = LocalStatusSheet.current
    val isStrip = sheet?.stop == SheetStop.Strip
    // The strip has the top of the page
    LaunchedEffect(isStrip) { if (isStrip) scroll.animateScrollTo(0) }
    val showSection = { section: StationSection ->
        scope.launch {
            // There first has to be a place to show it in, under a header of its whole height
            if (isStrip) sheet.go(SheetStop.Half)
            sectionTops[section]?.let { scroll.animateScrollTo((detailsTop + it - topBarOffsetPx).coerceAtLeast(0)) }
        }
        Unit
    }
    val haptics = rememberHaptics()
    val openLine = { lineId: String ->
        haptics.perform(HapticFeedbackType.ContextClick)
        Analytics.track("service_status_line_pressed", mapOf("lineId" to lineId, "source" to "station"))
        onOpenLine(lineId)
    }
    val openTrain = { lineId: String, trainNumber: Int ->
        haptics.perform(HapticFeedbackType.ContextClick)
        onOpenTrain(lineId, trainNumber)
    }
    val openUpdate = { updateId: String ->
        haptics.perform(HapticFeedbackType.ContextClick)
        onOpenUpdate(updateId)
    }
    val station = viewModel.stations[stationId] ?: return
    val name = texts.stationName(stationId)
    val context = LocalContext.current
    val overPhoto = station.imageUri != null
    val collapseThresholdPx = with(LocalDensity.current) { 140.dp.toPx() }
    val scrolledPastHeader by remember { derivedStateOf { scroll.value > collapseThresholdPx } }

    Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
        Column(Modifier.fillMaxSize().verticalScroll(scroll)) {
            StationHeader(
                name = name,
                imageUri = station.imageUri,
                scrollOffsetPx = { scroll.value },
                ui = ui,
                texts = texts,
                // The status pill goes to what is wrong at the station, when anything is; the open pill to its entrances
                onShowStatus = { showSection(StationSection.Disruptions) },
                onShowOpen = { showSection(StationSection.Entrances) },
                hasSwitch = hasSwitch,
            )
            Column(
                Modifier
                    .onGloballyPositioned { detailsTop = it.positionInParent().y.toInt() }
                    .padding(horizontal = 16.dp)
                    .padding(top = 16.dp, bottom = 28.dp + if (hasSwitch) StationSwitchRoom else 0.dp)
                    .navigationBarsPadding()
                    .animateContentSize(),
                verticalArrangement = Arrangement.spacedBy(20.dp),
            ) {
                val track = { section: StationSection -> Modifier.onGloballyPositioned { sectionTops[section] = it.positionInParent().y.toInt() } }
                StationDetails(stationId, ui, rail, texts, alert, viewModel, track, openLine, openTrain, openUpdate, onCustomizeAlerts = { showAlertSheet = true })
            }
        }

        StationTopBar(
            name = name,
            overPhoto = overPhoto,
            scrolled = scrolledPastHeader,
            followed = alert.alert != null,
            onClose = onClose,
            onShowAlerts = {
                if (alert.alert != null) showAlertSheet = true
                else bellAlert.turnOn {}
            },
            // As on iOS: directions to the station, in the maps app
            onDirections = station.lat?.let { lat -> station.lon?.let { lon -> { ExternalActions.openInMaps(context, lat, lon, name) } } },
            modifier = Modifier.align(Alignment.TopCenter),
        )
        // The photo and the bar cover the sheet's own handle
        if (sheet != null) {
            val handle = if (overPhoto) Color.White.copy(alpha = 0.7f) else MaterialTheme.colorScheme.outlineVariant
            Box(Modifier.align(Alignment.TopCenter).padding(top = 10.dp).size(width = 32.dp, height = 4.dp).background(handle, CircleShape))
        }
    }

    if (showAlertSheet) {
        StationAlertSheet(
            stationId = stationId,
            actions = alert,
            station = station,
            rail = rail,
            texts = texts,
            onDismiss = { showAlertSheet = false },
        )
    }
}

/**
 * The card of a route's stations (iOS RouteStationsScreen), opened from the route list and route details: the origin's
 * first, with a switch to the destination's. The map behind it or beside it goes along.
 */
@Composable
fun RouteStationsScreen(
    key: RouteStationsKey,
    stations: StationsRepository,
    onSelect: (String) -> Unit,
    onClose: () -> Unit,
    onOpenLine: (String) -> Unit,
    onOpenTrain: (lineId: String, trainNumber: Int) -> Unit,
    onOpenUpdate: (String) -> Unit,
) {
    // The route list may be between a station and itself
    val stationIds = listOf(key.originId, key.destinationId).distinct()
    val hasSwitch = stationIds.size > 1
    val sheet = LocalStatusSheet.current
    Box(Modifier.fillMaxSize()) {
        Crossfade(key.stationId, animationSpec = tween(250), label = "Route station") { stationId ->
            StationScreen(stationId, onClose, onOpenLine, onOpenTrain, onOpenUpdate, hasSwitch)
        }
        if (hasSwitch) {
            RouteStationSwitch(
                stationIds, key.stationId, stations, onSelect,
                // The page is as tall as the sheet gets, and the switch at the foot of what is in view of it
                Modifier.align(Alignment.TopCenter).layout { measurable, constraints ->
                    val switch = measurable.measure(constraints.copy(minHeight = 0))
                    layout(switch.width, constraints.maxHeight) { switch.place(0, (sheet?.covered ?: constraints.maxHeight) - switch.height) }
                }.navigationBarsPadding(),
            )
        }
    }
}

/** The route's origin and destination, as the two halves of a segmented control that floats over the card's foot. */
@Composable
private fun RouteStationSwitch(stationIds: List<String>, selected: String, stations: StationsRepository, onSelect: (String) -> Unit, modifier: Modifier) {
    val scheme = MaterialTheme.colorScheme
    val language = currentLanguage()
    val haptics = rememberHaptics()
    Surface(
        shape = CircleShape,
        color = scheme.surfaceContainerHigh,
        shadowElevation = 6.dp,
        modifier = modifier.padding(horizontal = 16.dp, vertical = 12.dp).widthIn(max = 480.dp),
    ) {
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
            stationIds.forEachIndexed { index, stationId ->
                SegmentedButton(
                    selected = stationId == selected,
                    onClick = {
                        if (stationId == selected) return@SegmentedButton
                        haptics.perform(HapticFeedbackType.ContextClick)
                        onSelect(stationId)
                    },
                    shape = SegmentedButtonDefaults.itemShape(index, stationIds.size),
                    colors = SegmentedButtonDefaults.colors(inactiveContainerColor = Color.Transparent),
                    // No tick on the chosen one: its fill says so, and the names have the room
                    icon = {},
                    modifier = Modifier.heightIn(min = 48.dp),
                ) {
                    Text(
                        stations[stationId]?.let { it.shortName(language) ?: it.name(language) }.orEmpty(),
                        style = MaterialTheme.typography.labelLarge.withSkin(BetterRailTheme.skin.labelFont),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

@Composable
private fun StationDetails(
    stationId: String,
    ui: StationCardUi,
    rail: RailLines,
    texts: StatusTexts,
    alert: StationAlertActions,
    viewModel: StationCardViewModel,
    track: (StationSection) -> Modifier,
    onOpenLine: (String) -> Unit,
    onOpenTrain: (lineId: String, trainNumber: Int) -> Unit,
    onOpenUpdate: (String) -> Unit,
    onCustomizeAlerts: () -> Unit,
) {
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val context = LocalContext.current
    val info = ui.info
    val announced = remember(stationId, ui.snapshot, info) { stationUpdates(stationId, ui.snapshot?.updates, info?.notices.orEmpty()) }
    /** The line a disruption of the station's is on, for the picture of where it is */
    val lineOf = { d: Disruption -> ui.snapshot?.lines?.firstOrNull { line -> line.disruptions.any { it.id == d.id } }?.lineId }

    info?.closed?.let { closed ->
        Card(
            shape = StatusCardShape,
            colors = CardDefaults.cardColors(containerColor = statusCardContainer()),
            border = BorderStroke(1.dp, colors.destroy),
            modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
        ) {
            Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    stringResource(R.string.serviceStatus_station_stationClosed),
                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold).withSkin(skin.headingFont),
                    color = colors.destroy,
                )
                closed.until?.let { until ->
                    val date = runCatching { LocalDate.parse(until.take(10)) }.getOrNull()
                    if (date != null) {
                        val label = date.format(DateTimeFormatter.ofPattern("EEE, d MMM", Locale.forLanguageTag(texts.language.code)))
                        Text(
                            stringResource(R.string.serviceStatus_station_stationClosedUntil, label),
                            style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                            color = scheme.onSurface,
                        )
                    }
                }
                closed.text?.let {
                    Text(it, style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont), color = scheme.onSurface)
                }
            }
        }
    }

    if (ui.status.disruptions.isNotEmpty()) {
        Section(stringResource(R.string.serviceStatus_station_disruptions), track(StationSection.Disruptions)) {
            DisruptionCards(ui.status.disruptions, { lineOf(it) }, rail, viewModel.stations, texts, onSelectTrain = onOpenTrain)
        }
    }

    if (announced.updates.isNotEmpty()) {
        Section(stringResource(R.string.serviceStatus_updates_tab)) { ServiceUpdateRows(announced.updates, rail, texts, onOpenUpdate) }
    }

    if (ui.status.runningLines.isNotEmpty()) {
        Section(stringResource(R.string.serviceStatus_station_linesHere)) {
            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                ui.status.runningLines.forEachIndexed { index, line ->
                    StationLineRow(line, texts, statusGroupedItemShape(index, ui.status.runningLines.size)) { onOpenLine(line.line.id) }
                }
            }
        }
    }

    if (announced.notices.isNotEmpty()) {
        Section(stringResource(R.string.serviceStatus_station_notices)) { announced.notices.forEach { NoticeCard(it) } }
    }

    Section(stringResource(R.string.stationAlerts_cardTitle), track(StationSection.Alerts)) {
        StationAlertsCard(stationId, alert, rail, texts, onCustomize = onCustomizeAlerts)
    }

    if (ui.infoLoading && info == null) {
        Box(Modifier.fillMaxWidth().padding(vertical = 12.dp), contentAlignment = Alignment.Center) {
            LoadingIndicator(Modifier.size(40.dp), color = scheme.primary)
        }
    }
    if (ui.infoError && info == null) {
        Text(
            stringResource(R.string.serviceStatus_station_infoUnavailable),
            style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
            color = scheme.onSurfaceVariant,
            modifier = Modifier.padding(horizontal = 4.dp),
        )
    }

    if (info != null && info.entrances.isNotEmpty()) {
        Section(stringResource(R.string.serviceStatus_station_entrances), track(StationSection.Entrances)) {
            info.entrances.forEach { EntranceCard(it.forDisplay(stationId, texts::string), ui.clock, texts) }
        }
    }

    if (info != null) {
        Information(info)
        if (info.link.isNotEmpty()) {
            Section(null) {
                // iOS: the Israel Railways site, with a globe, as a plain row
                LinkRow(
                    label = stringResource(R.string.station_railwaysSite),
                    leadingIcon = painterResource(R.drawable.symbol_language),
                    onClick = { ExternalActions.openLink(context, info.link) },
                )
            }
        }
    }
}

/** A line calling at the station (iOS StationPanel `linesCard`): its colour, its name and how it is running. A tap opens its page. */
@Composable
private fun StationLineRow(line: StationLineStatus, texts: StatusTexts, shape: Shape, onClick: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val name = line.line.name.forLanguage(texts.language)
    val level = line.status?.let(texts::lineLevels) ?: texts.levelLabel(line.level)
    Surface(
        onClick = onClick,
        shape = shape,
        color = statusCardContainer(),
        modifier = Modifier
            .fillMaxWidth()
            .ignoreSlides()
            .semantics(mergeDescendants = true) {
                role = Role.Button
                contentDescription = "$name, $level"
            },
    ) {
        ListItem(
            modifier = Modifier.heightIn(min = 60.dp),
            colors = ListItemDefaults.colors(containerColor = Color.Transparent),
            leadingContent = {
                Box(Modifier.width(6.dp).height(30.dp).clip(CircleShape).background(parseHex(line.line.color)))
            },
            headlineContent = {
                Text(
                    name,
                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                    color = scheme.onSurface,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            },
            supportingContent = {
                Text(
                    level,
                    style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                    color = levelInk(line.level),
                )
            },
        )
    }
}

@Composable
private fun Section(title: String?, modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Column(modifier, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (title != null) {
            Text(
                title,
                style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
                color = scheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 4.dp).semantics { heading() },
            )
        }
        content()
    }
}

/** A notice from the station's page. Its date is left off: the page keeps it from the notice's first posting, long stale. */
@Composable
private fun NoticeCard(notice: StationNotice) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Card(
        shape = StatusCardShape,
        colors = CardDefaults.cardColors(containerColor = statusCardContainer()),
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
    ) {
        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (notice.header.isNotEmpty()) {
                Text(
                    notice.header,
                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                    color = scheme.onSurface,
                )
            }
            if (notice.content.isNotEmpty()) {
                Text(
                    notice.content,
                    style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                    color = scheme.onSurfaceVariant,
                )
            }
        }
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
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Section(stringResource(R.string.serviceStatus_station_information)) {
        Card(
            shape = StatusCardShape,
            colors = CardDefaults.cardColors(containerColor = statusCardContainer()),
            modifier = Modifier.fillMaxWidth(),
        ) {
            Column(Modifier.fillMaxWidth()) {
                rows.forEachIndexed { index, (label, value) ->
                    if (index > 0) {
                        HorizontalDivider(
                            modifier = Modifier.padding(horizontal = 16.dp),
                            thickness = 0.5.dp,
                            color = scheme.outlineVariant.copy(alpha = 0.55f),
                        )
                    }
                    Row(
                        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp).semantics(mergeDescendants = true) {},
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            stringResource(label),
                            style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                            color = scheme.onSurfaceVariant,
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            value,
                            style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                            color = scheme.onSurface,
                            textAlign = TextAlign.End,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun LinkRow(label: String, leadingIcon: Painter, onClick: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val dark = BetterRailTheme.colors.isDark
    Surface(
        onClick = onClick,
        shape = StatusCardShape,
        color = statusCardContainer(),
        modifier = Modifier.fillMaxWidth().ignoreSlides().semantics(mergeDescendants = true) { role = Role.Button },
    ) {
        ListItem(
            modifier = Modifier.heightIn(min = 56.dp),
            colors = ListItemDefaults.colors(containerColor = Color.Transparent),
            leadingContent = {
                Box(
                    Modifier.size(36.dp).clip(CircleShape).background(scheme.primary.tinted(if (dark) 0.20f else 0.12f)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(leadingIcon, contentDescription = null, tint = scheme.primary, modifier = Modifier.size(20.dp))
                }
            },
            headlineContent = {
                Text(
                    label,
                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                    color = scheme.onSurface,
                )
            },
        )
    }
}

/**
 * One entrance (RN entrance-card.tsx): whether it is open and until when, and the gates' hours with today's row
 * picked out, so a "Closed" on another day's row doesn't read as now. The ticket office's and the customer-service
 * desk's hours are left off.
 */
@Composable
private fun EntranceCard(entrance: StationEntrance, clock: WallClock, texts: StatusTexts) {
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val rows = hoursOfKind(entrance, StationHoursKind.Entrance)
    val state = stationOpenState(listOf(entrance), clock)
    val badge = openBadgeOf(state, clock)
    Card(
        shape = StatusCardShape,
        colors = CardDefaults.cardColors(containerColor = statusCardContainer()),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            // The name at the start, the open badge at the card's end edge
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    entrance.name,
                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold).withSkin(skin.labelFont),
                    color = scheme.onSurface,
                    modifier = Modifier.weight(1f),
                )
                badge?.let { OpenBadgeLabel(it, openBadgeText(it, texts.openStateDetail(state, clock.day))) }
            }
            entrance.address?.takeIf { it != entrance.name }?.let {
                Text(it, style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont), color = scheme.onSurfaceVariant)
            }
            if (rows.isNotEmpty()) {
                Column(
                    Modifier
                        .fillMaxWidth()
                        .clip(StatusInsetShape)
                        .background(statusInsetContainer())
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    rows.forEach { row ->
                        val today = clock.day in row.days
                        val weight = if (today) FontWeight.SemiBold else FontWeight.Normal
                        val color = if (today) scheme.onSurface else scheme.onSurfaceVariant
                        Row(
                            Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Text(
                                dayRangeLabel(row.days, texts::dayName),
                                style = MaterialTheme.typography.bodyMedium.copy(fontWeight = weight).withSkin(skin.labelFont),
                                color = color,
                                modifier = Modifier.weight(1f),
                            )
                            Text(
                                hoursLabel(row),
                                style = MaterialTheme.typography.bodyMedium.copy(
                                    fontWeight = weight,
                                    fontFeatureSettings = "tnum",
                                ).withSkin(skin.labelFont),
                                color = color,
                                textAlign = TextAlign.End,
                            )
                        }
                    }
                }
            }
            entrance.inactiveElevators?.let {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.destroy.tinted(if (colors.isDark) 0.16f else 0.10f))
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Icon(Icons.Filled.Warning, contentDescription = null, tint = colors.destroy, modifier = Modifier.size(16.dp))
                    Text(
                        "${stringResource(R.string.serviceStatus_station_elevatorsOut)}: $it",
                        style = MaterialTheme.typography.bodySmall.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                        color = colors.destroy,
                    )
                }
            }
        }
    }
}

/** Open (green), closing soon (orange) or closed (red), as a tonal pill with a dot and a few words. */
@Composable
private fun OpenBadgeLabel(badge: OpenBadge, text: String) {
    val dark = BetterRailTheme.colors.isDark
    val level = when (badge) {
        OpenBadge.Open -> ServiceStatusLevel.GoodService
        OpenBadge.ClosingSoon -> ServiceStatusLevel.MinorDelays
        OpenBadge.Closed -> ServiceStatusLevel.SevereDelays
    }
    val dot = levelColor(level)
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        modifier = Modifier
            .widthIn(max = 220.dp)
            .clip(CircleShape)
            .background(dot.tinted(if (dark) 0.18f else 0.12f))
            .padding(horizontal = 10.dp, vertical = 4.dp),
    ) {
        Box(Modifier.size(7.dp).clip(CircleShape).background(dot))
        Text(
            text,
            style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(BetterRailTheme.skin.labelFont),
            color = levelInk(level),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** "Open until 22:30", "Closing soon", "Closed · opens 05:00", or the badge's word alone. */
@Composable
internal fun openBadgeText(badge: OpenBadge, detail: String?): String {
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

// --- The header & pinned floating controls ------------------------------------------------------------------

private val GREEN_DOT = Color(0xFF4CD964)
private val GREY_DOT = Color(0xFFAEAEB2)

/**
 * Floating top bar over the station header: keeps 48dp Close (start) and Alert Bell (end) buttons accessible at all
 * times, fading in a tonal bar and the station's name once the hero header scrolls off-screen.
 */
@Composable
private fun StationTopBar(
    name: String,
    overPhoto: Boolean,
    scrolled: Boolean,
    followed: Boolean,
    onClose: () -> Unit,
    onShowAlerts: () -> Unit,
    onDirections: (() -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val dark = BetterRailTheme.colors.isDark
    // SystemBarIcons keeps status bar icons light whenever overPhoto is true, so the scrolled bar stays dark over a photo
    val barBgTarget = when {
        !scrolled -> Color.Transparent
        overPhoto && !dark -> Color(0xFF1C1C1E).copy(alpha = 0.94f)
        else -> scheme.surfaceContainer
    }
    val barBg by animateColorAsState(barBgTarget, tween(200), label = "stationBarBg")
    val titleAlpha by animateFloatAsState(if (scrolled) 1f else 0f, tween(200), label = "stationBarTitle")
    val lightOnBar = overPhoto && (!dark || !scrolled)
    val titleColor = if (overPhoto && !dark) Color.White else scheme.onSurface
    val sheet = LocalStatusSheet.current

    Row(
        modifier
            .fillMaxWidth()
            .background(barBg)
            .then(if (sheet != null) Modifier.padding(top = StatusSheetHandleRoom) else Modifier.windowInsetsPadding(WindowInsets.statusBars))
            .padding(horizontal = 8.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        RoundHeaderButton(
            label = stringResource(R.string.common_close),
            overPhoto = lightOnBar && !scrolled,
            darkSurface = overPhoto && !dark && scrolled,
            onClick = onClose,
        ) { tint ->
            Icon(Icons.Filled.Close, contentDescription = null, tint = tint, modifier = Modifier.size(20.dp))
        }
        Text(
            name,
            style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold).withSkin(skin.headingFont),
            color = titleColor,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            // In place of the header's, which has no room on the strip
            modifier = Modifier.weight(1f).padding(horizontal = 4.dp)
                .graphicsLayer { alpha = maxOf(titleAlpha, 2 * (sheet?.folded ?: 0f) - 1) },
        )
        onDirections?.let {
            RoundHeaderButton(
                label = stringResource(R.string.station_directions),
                overPhoto = lightOnBar && !scrolled,
                darkSurface = overPhoto && !dark && scrolled,
                onClick = it,
            ) { tint ->
                TintedIcon(R.drawable.symbol_directions, tint, 20.dp)
            }
        }
        RoundHeaderButton(
            label = stringResource(if (followed) R.string.stationAlerts_alertsOn else R.string.stationAlerts_toggle),
            selected = followed,
            overPhoto = lightOnBar && !scrolled,
            darkSurface = overPhoto && !dark && scrolled,
            onClick = onShowAlerts,
        ) { tint ->
            Icon(
                if (followed) Icons.Filled.Notifications else Icons.Outlined.Notifications,
                contentDescription = null,
                tint = tint,
                modifier = Modifier.size(20.dp),
            )
        }
    }
}

@Composable
private fun RoundHeaderButton(
    label: String,
    selected: Boolean = false,
    overPhoto: Boolean,
    darkSurface: Boolean,
    onClick: () -> Unit,
    content: @Composable (tint: Color) -> Unit,
) {
    val scheme = MaterialTheme.colorScheme
    // As on iOS, a selected button (the bell, following) keeps the same chrome; only its icon changes
    val bg by animateColorAsState(
        targetValue = when {
            overPhoto -> Color.Black.copy(alpha = 0.48f)
            darkSurface -> Color.White.copy(alpha = 0.14f)
            else -> statusPillContainer()
        },
        animationSpec = tween(200),
        label = "headerBtnBg",
    )
    val tint = when {
        overPhoto || darkSurface -> Color.White
        else -> scheme.onSurface
    }
    IconButton(
        onClick = onClick,
        modifier = Modifier.size(48.dp).semantics {
            contentDescription = label
            this.selected = selected
        },
    ) {
        Box(Modifier.size(40.dp).clip(CircleShape).background(bg), contentAlignment = Alignment.Center) {
            content(tint)
        }
    }
}

/**
 * The top of a station's card (RN station-header.tsx): the station's photo across the screen, its name over it, and
 * two pills saying how it is doing and whether it is open. Without a photo, the same layout on the surface colour. On a sheet
 * drawn down to its strip it is only as high as that, for the pills to stay in view, with the name in the bar.
 */
@Composable
private fun StationHeader(
    name: String,
    imageUri: String?,
    scrollOffsetPx: () -> Int,
    ui: StationCardUi,
    texts: StatusTexts,
    onShowStatus: () -> Unit,
    onShowOpen: () -> Unit,
    hasSwitch: Boolean,
) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val overPhoto = imageUri != null
    val sheet = LocalStatusSheet.current
    val density = LocalDensity.current
    val foot = statusSheetFoot(hasSwitch)
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        // The photos are about 3:2; the header keeps the photo's shape within reason
        val height = if (overPhoto) (maxWidth * (2f / 3f)).coerceIn(PHOTO_HEIGHT.start, PHOTO_HEIGHT.endInclusive) else HEADER_HEIGHT
        val whole = with(density) { height.roundToPx() }
        fun shown() = sheet?.covered?.coerceIn(0, whole) ?: whole
        Box(
            Modifier
                .fillMaxWidth()
                .layout { measurable, constraints ->
                    val header = measurable.measure(constraints.copy(minHeight = shown(), maxHeight = shown()))
                    layout(header.width, header.height) { header.place(0, 0) }
                }
                .clip(RoundedCornerShape(0.dp)),
        ) {
            if (imageUri != null) {
                AsyncImage(
                    model = imageUri,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier
                        .fillMaxSize()
                        .graphicsLayer { translationY = scrollOffsetPx() * 0.28f },
                )
                Box(
                    Modifier.fillMaxSize().background(
                        Brush.verticalGradient(
                            0f to Color.Black.copy(alpha = 0.42f),
                            0.35f to Color.Black.copy(alpha = 0.08f),
                            0.72f to Color.Black.copy(alpha = 0.56f),
                            1f to Color.Black.copy(alpha = 0.84f),
                        ),
                    )
                        // The name is then where the photo is brightest
                        .drawBehind { drawRect(Color.Black, alpha = 0.4f * (sheet?.folded ?: 0f)) },
                )
            }
            Column(
                Modifier
                    .align(Alignment.BottomStart)
                    .fillMaxWidth()
                    // Over what the sheet has at its foot, where it ends at that
                    .layout { measurable, constraints ->
                        val under = sheet?.let { shown() - minOf(whole, it.covered - foot) } ?: 0
                        val texts = measurable.measure(constraints.copy(minHeight = 0, maxHeight = Constraints.Infinity))
                        layout(texts.width, texts.height + under) { texts.place(0, 0) }
                    }
                    .padding(horizontal = 16.dp, vertical = 16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(
                    name,
                    style = MaterialTheme.typography.headlineMedium.withSkin(skin.headingFont),
                    color = if (overPhoto) Color.White else scheme.onSurface,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.semantics { heading() }.graphicsLayer { alpha = 1 - 2 * (sheet?.folded ?: 0f) },
                )
                if (sheet?.stop == SheetStop.Strip) {
                    // In one row, however long
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        StatusPill(ui, texts, overPhoto, onShowStatus, Modifier.weight(1f, fill = false))
                        OpenPill(ui.openState, ui.clock.day, texts, overPhoto, onShowOpen, Modifier.weight(1f, fill = false))
                    }
                } else {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        StatusPill(ui, texts, overPhoto, onShowStatus)
                        OpenPill(ui.openState, ui.clock.day, texts, overPhoto, onShowOpen)
                    }
                }
            }
        }
    }
}

/** A dot in a colour and a few words, on an interactive M3 pill. [heading] is read out before the words, not drawn. */
@Composable
private fun Pill(heading: String, dot: Color, text: String, overPhoto: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Surface(
        onClick = onClick,
        shape = CircleShape,
        color = if (overPhoto) Color.Black.copy(alpha = 0.50f) else statusCardContainer(),
        border = BorderStroke(
            width = 1.dp,
            color = if (overPhoto) Color.White.copy(alpha = 0.24f) else scheme.outlineVariant.copy(alpha = 0.7f),
        ),
        modifier = modifier.semantics(mergeDescendants = true) {
            role = Role.Button
            contentDescription = "$heading: $text"
        },
    ) {
        Row(
            Modifier.heightIn(min = 36.dp).padding(horizontal = 13.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            Box(Modifier.size(8.dp).clip(CircleShape).background(dot))
            Text(
                text,
                style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                color = if (overPhoto) Color.White else scheme.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

/** How the station is doing: "Good service", "Delays · Minor delays", "Cancellations", "Closed". */
@Composable
private fun StatusPill(ui: StationCardUi, texts: StatusTexts, overPhoto: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val kind = ui.kind
    // On the darkened photo the brighter (dark-mode) colour reads best
    val dot = if (kind == null) GREY_DOT else stationKindColor(kind, overPhoto || BetterRailTheme.colors.isDark)
    val label = kind?.let(texts::stationKindLabel) ?: "…"
    val level = ui.status.level
    // A lone cancellation is filed under severe delays, which its pill shouldn't say
    val showsLevel = kind == StationStatusKind.Delays || (kind == StationStatusKind.Cancellations && level != ServiceStatusLevel.SevereDelays)
    val detail = if (showsLevel && level != null) texts.levelLabel(level) else null
    Pill(stringResource(R.string.serviceStatus_station_status), dot, detail?.let { "$label · $it" } ?: label, overPhoto, onClick, modifier)
}

/** Open or closed, and until or from when. */
@Composable
private fun OpenPill(
    state: OpenState?, today: Int, texts: StatusTexts, overPhoto: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier,
) {
    val heading = stringResource(R.string.serviceStatus_station_openNow)
    if (state == null || state == OpenState.Unknown) {
        Pill(heading, GREY_DOT, if (state == null) "…" else "–", overPhoto, onClick, modifier)
        return
    }
    val open = state is OpenState.Open
    val word = stringResource(if (open) R.string.serviceStatus_station_open else R.string.serviceStatus_station_closedNow)
    val detail = texts.openStateDetail(state, today)
    Pill(heading, if (open) GREEN_DOT else GREY_DOT, detail?.let { "$word · $it" } ?: word, overPhoto, onClick, modifier)
}

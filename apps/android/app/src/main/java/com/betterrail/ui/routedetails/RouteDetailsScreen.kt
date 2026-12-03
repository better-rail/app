package com.betterrail.ui.routedetails

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsBottomHeight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.IconButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import com.betterrail.ui.rememberHaptics
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.R
import com.betterrail.data.routes.ConnectionStatus
import com.betterrail.data.routes.Train
import com.betterrail.data.routes.acrossTheIsland
import com.betterrail.data.routes.alternativeChangeStations
import com.betterrail.data.routes.connectionStatus
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.time.DateFormatting
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.components.ChangeDirectionButton
import com.betterrail.ui.components.HeaderGlyph
import com.betterrail.ui.components.LocalSnackbarHostState
import com.betterrail.ui.components.RouteHeader
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.navigation.RouteDetailsKey
import com.betterrail.ui.navigation.SelectStationKey
import com.betterrail.ui.navigation.SelectionType
import com.betterrail.ui.routelist.shareRoute
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.use12HourClock
import kotlinx.coroutines.launch

@Composable
fun RouteDetailsScreen(
    key: RouteDetailsKey,
    stations: StationsRepository,
    onBack: () -> Unit,
    onChangeStation: (SelectStationKey) -> Unit,
    onReplace: (RouteDetailsKey) -> Unit,
    viewModel: RouteDetailsViewModel = hiltViewModel<RouteDetailsViewModel, RouteDetailsViewModel.Factory>(
        key = key.toString(),
        creationCallback = { it.create(key) },
    ),
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val isFavorite by viewModel.isFavorite.collectAsStateWithLifecycle()
    val colors = BetterRailTheme.colors
    val language = currentLanguage()
    val twelveHour = use12HourClock()
    val context = LocalContext.current
    val haptics = rememberHaptics()
    val snackbar = LocalSnackbarHostState.current
    val scope = rememberCoroutineScope()
    var showEntireRoute by rememberSaveable { mutableStateOf(false) }
    var menuOpen by remember { mutableStateOf(false) }
    val origin = stations[key.originId]
    val destination = stations[key.destinationId]
    val name = { id: Int -> stations[id.toString()]?.name(language).orEmpty() }

    // The route is gone (e.g. the timetable changed after process death): back to the list
    LaunchedEffect(state.failed) { if (state.failed && state.route == null) onBack() }

    Column(Modifier.fillMaxSize().background(colors.background)) {
        RouteHeader(origin = origin, destination = destination, language = language, onBack = onBack) {
            IconButton(onClick = {
                val added = viewModel.toggleFavorite()
                haptics.perform(if (added) HapticFeedbackType.Confirm else HapticFeedbackType.ContextClick)
                if (added) scope.launch { snackbar.showSnackbar(context.getString(R.string.favorites_added)) }
            }) {
                TintedIcon(
                    if (isFavorite) R.drawable.ic_star_fill else R.drawable.ic_star,
                    if (isFavorite) colors.yellow.copy(alpha = 0.75f) else HeaderGlyph,
                    27.dp,
                    height = 25.dp,
                    contentDescription = stringResource(R.string.favorites_title),
                )
            }
            Box {
                IconButton(onClick = { menuOpen = true }) {
                    TintedIcon(R.drawable.ic_ellipsis_regular, HeaderGlyph, 23.dp, contentDescription = stringResource(R.string.routes_routeActions))
                }
                DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                    DropdownMenuItem(text = { Text(stringResource(R.string.routes_share)) }, onClick = {
                        menuOpen = false
                        state.route?.let { shareRoute(context, it, origin?.name(language), destination?.name(language), language, twelveHour) }
                    })
                    DropdownMenuItem(
                        text = { Text(stringResource(if (showEntireRoute) R.string.routeDetails_hideAllStations else R.string.routeDetails_showAllStations)) },
                        onClick = {
                            menuOpen = false
                            showEntireRoute = !showEntireRoute
                        },
                    )
                }
            }
        }

        val route = state.route
        if (route == null) {
            Box(Modifier.fillMaxWidth().padding(top = 32.dp), contentAlignment = Alignment.TopCenter) {
                LoadingIndicator(Modifier.size(56.dp), color = colors.dim)
            }
            return@Column
        }

        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(top = 16.dp)) {
            when {
                route.overtakenBy != null -> RouteWarning(
                    emoji = "⚠️",
                    title = stringResource(R.string.routeDetails_overtakenWarning),
                    text = stringResource(
                        R.string.routeDetails_overtakenWarningText,
                        DateFormatting.time(route.overtakenBy.departureTime, twelveHour),
                        DateFormatting.time(route.overtakenBy.arrivalTime, twelveHour),
                    ),
                    link = stringResource(R.string.routeDetails_overtakenWarningLink, DateFormatting.time(route.overtakenBy.departureTime, twelveHour)),
                    // The faster train becomes this screen's route, so picking a change station or restoring starts from it
                    onLink = { viewModel.overtakingRouteKey()?.let(onReplace) },
                )
                route.isMuchLonger -> RouteWarning(
                    emoji = "🕰",
                    title = stringResource(R.string.routeDetails_routeWarning),
                    text = stringResource(R.string.routeDetails_routeWarningText),
                )
            }
            route.trains.forEachIndexed { index, train ->
                TrainLeg(train, showEntireRoute, twelveHour, name)
                val next = route.trains.getOrNull(index + 1)
                if (next != null) {
                    ExchangeDetails(train, next, name(train.destinationStationId), language) { ids, trainStart, same, across ->
                        onChangeStation(
                            SelectStationKey(
                                selection = SelectionType.Via,
                                stationIds = ids,
                                currentStationId = train.destinationStationId.toString(),
                                trainStartId = trainStart,
                                samePlatformIds = same,
                                acrossPlatformIds = across,
                                replacing = key,
                            ),
                        )
                    }
                }
            }
            Spacer(Modifier.height(80.dp))
            Spacer(Modifier.windowInsetsBottomHeight(WindowInsets.navigationBars))
        }
    }
}

@Composable
private fun TrainLeg(train: Train, showEntireRoute: Boolean, twelveHour: Boolean, name: (Int) -> String) {
    val colors = BetterRailTheme.colors
    Column(Modifier.background(colors.background)) {
        RouteChangeWarnings(train, name)
        val routeStations = train.routeStations
        val originIndex = routeStations.indexOfFirst { it.stationId == train.originStationId }
        val destinationIndex = routeStations.indexOfFirst { it.stationId == train.destinationStationId }
        val entire = showEntireRoute && routeStations.isNotEmpty() && originIndex >= 0 && destinationIndex >= 0

        if (entire) {
            routeStations.take(originIndex).forEachIndexed { i, station ->
                RouteStopRow(
                    name(station.stationId), DateFormatting.clockTime(station.arrivalTime, twelveHour),
                    DateFormatting.delayedClockTime(station.arrivalTime, train.delay, twelveHour),
                    top = if (i == 0) LineState.Hidden else LineState.Idle, outsideJourney = true, cancelled = station.cancelled,
                )
            }
        }
        RouteStationRow(
            stationName = name(train.originStationId),
            time = DateFormatting.time(train.departureTime, twelveHour),
            platform = train.originPlatform,
            platformChanged = train.originPlatformChanged,
            delay = train.delay,
            trainNumber = train.trainNumber,
            lastStop = train.lastStopStationId?.let(name),
            lastStopChanged = train.isLastStopChanged,
        )
        if (entire) {
            val between = routeStations.subList(originIndex + 1, destinationIndex.coerceAtLeast(originIndex + 1))
            if (between.isEmpty()) RouteLine()
            between.forEach { station ->
                RouteStopRow(
                    name(station.stationId), DateFormatting.clockTime(station.arrivalTime, twelveHour),
                    DateFormatting.delayedClockTime(station.arrivalTime, train.delay, twelveHour), cancelled = station.cancelled,
                )
            }
        } else if (train.stopStations.isEmpty()) {
            RouteLine()
        } else {
            train.stopStations.forEach { stop ->
                RouteStopRow(
                    name(stop.stationId), DateFormatting.time(stop.departureTime, twelveHour),
                    DateFormatting.delayedTime(stop.departureTime, train.delay, twelveHour), cancelled = stop.cancelled,
                )
            }
        }
        RouteStationRow(
            stationName = name(train.destinationStationId),
            time = DateFormatting.time(train.arrivalTime, twelveHour),
            delayedTime = DateFormatting.delayedTime(train.arrivalTime, train.delay, twelveHour),
            platform = train.destinationPlatform,
            platformChanged = train.destinationPlatformChanged,
        )
        if (entire) {
            val after = routeStations.drop(destinationIndex + 1)
            after.forEachIndexed { i, station ->
                RouteStopRow(
                    name(station.stationId), DateFormatting.clockTime(station.arrivalTime, twelveHour),
                    DateFormatting.delayedClockTime(station.arrivalTime, train.delay, twelveHour),
                    bottom = if (i == after.lastIndex) LineState.Hidden else LineState.Idle, outsideJourney = true, cancelled = station.cancelled,
                )
            }
        }
    }
}

@Composable
private fun RouteChangeWarnings(train: Train, name: (Int) -> String) {
    if (train.isCancelled) {
        RouteWarning("🚫", stringResource(R.string.routeDetails_trainCancelled), stringResource(R.string.routeDetails_trainCancelledText))
        return
    }
    val changes = buildList {
        if (train.originCancelled) add(stringResource(R.string.routeDetails_skippedStationText, name(train.originStationId)))
        if (train.destinationCancelled) add(stringResource(R.string.routeDetails_skippedStationText, name(train.destinationStationId)))
        if (train.isLastStopChanged) add(stringResource(R.string.routeDetails_lastStopChangedText, train.lastStopStationId?.let(name).orEmpty()))
    }
    if (changes.isNotEmpty()) RouteWarning("⚠️", stringResource(R.string.routeDetails_routeChanged), changes.joinToString("\n"))
}

private const val SAFE_DURATION_MINUTES = 3

/** The change between two trains: platforms, waiting time and whether it's safe (route-exchange-details.tsx). */
@Composable
private fun ExchangeDetails(
    first: Train,
    second: Train,
    stationName: String,
    language: AppLanguage,
    onChangeStation: (ids: List<String>, trainStart: String?, same: List<String>, across: List<String>) -> Unit,
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val haptics = rememberHaptics()
    val alternatives = remember(first, second) { alternativeChangeStations(first, second) }
    val arrival = first.arrivalTime.plusMinutes(first.delay.toLong())
    val departure = second.departureTime.plusMinutes(second.delay.toLong())
    // The delays put the connecting train's departure at or before our arrival
    val missed = !arrival.isBefore(departure)
    val waitMinutes = if (missed) 0L else IsraelTime.between(arrival, departure).toMinutes()
    val safe = waitMinutes >= SAFE_DURATION_MINUTES
    val live = if (safe) ConnectionStatus.Unknown else connectionStatus(first, second, IsraelTime.now())
    val across = acrossTheIsland(first.destinationStationId.toString(), first.destinationPlatform, second.originPlatform)
    val warningAmber = if (colors.isDark) Color(0xFFFFD60A) else Color(0xFF9A5800)
    val formatted = DateFormatting.plainDuration(waitMinutes, language)
    // Hebrew attaches כ with a hyphen before digits ("כ-5 דקות") but directly before words
    val waitText = if (language == AppLanguage.Hebrew && formatted.firstOrNull()?.isDigit() == true) "-$formatted" else formatted

    Row(Modifier.fillMaxWidth().background(colors.secondaryLighter).padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
        ChangeDirectionButton(
            onClick = if (alternatives.isEmpty()) null else {
                {
                    haptics.perform(HapticFeedbackType.ContextClick)
                    val runOrder = first.routeStations.map { it.stationId.toString() }
                    val ids = (listOf(first.destinationStationId.toString()) + alternatives).sortedBy { runOrder.indexOf(it) }
                    val platformAt = { train: Train, id: String -> train.routeStations.firstOrNull { it.stationId.toString() == id }?.platform }
                    val same = ids.filter { val off = platformAt(first, it); val on = platformAt(second, it); off != null && off > 0 && off == on }
                    val crossing = ids.filter { val off = platformAt(first, it); val on = platformAt(second, it); off != null && on != null && off > 0 && on > 0 && off != on && acrossTheIsland(it, off, on) }
                    val trainStart = if (second.isCancelled) null else second.routeStations.firstOrNull { !it.cancelled }?.stationId?.toString()
                    onChangeStation(ids, trainStart, same, crossing)
                }
            },
            contentDescription = stringResource(R.string.routeDetails_changeStation),
            modifier = Modifier.padding(end = 8.dp).rotate(90f).scale(0.95f),
        )
        Column(Modifier.weight(1f)) {
            Text("${stringResource(R.string.routeDetails_changeAt)}$stationName", style = skin.subheading(18f), color = colors.text, modifier = Modifier.padding(bottom = 4.dp))
            InfoRow(
                R.drawable.ic_important,
                if (first.destinationPlatform == second.originPlatform) "${stringResource(R.string.routeDetails_platformStay)} ${first.destinationPlatform}"
                else "${stringResource(R.string.routeDetails_platformChange)} ${second.originPlatform}",
            )
            if (across) InfoRow(R.drawable.ic_walking, stringResource(R.string.routeDetails_acrossPlatform))
            if (!missed && live == ConnectionStatus.Unknown) InfoRow(R.drawable.ic_clock, stringResource(R.string.routeDetails_waitingTime, waitText))
            if (live == ConnectionStatus.StillAtStation) {
                InfoRow(R.drawable.ic_info, stringResource(R.string.routeDetails_connectionStillAtStation), tint = warningAmber, bold = true)
            }
            if (!safe && live != ConnectionStatus.StillAtStation) {
                val text = when {
                    live == ConnectionStatus.Left -> R.string.routeDetails_connectionLeft
                    missed -> R.string.routeDetails_missedChange
                    else -> R.string.routeDetails_unsafeChange
                }
                InfoRow(R.drawable.ic_info, stringResource(text), tint = colors.error, bold = true)
            }
        }
    }
}

@Composable
private fun InfoRow(icon: Int, text: String, tint: Color? = null, bold: Boolean = false) {
    val colors = BetterRailTheme.colors
    Row(Modifier.padding(bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        TintedIcon(icon, tint, 25.dp, Modifier.padding(end = 5.dp))
        Text(text, style = BetterRailTheme.skin.label(16f, if (bold) FontWeight.Bold else FontWeight.Normal), color = tint ?: colors.text)
    }
}


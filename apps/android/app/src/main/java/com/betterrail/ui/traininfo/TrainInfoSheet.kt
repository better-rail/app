package com.betterrail.ui.traininfo

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Info
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.runtime.CompositionLocalProvider
import com.betterrail.R
import com.betterrail.data.routes.arrivalDelay
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.Train
import com.betterrail.data.routes.Wagon
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.formSheet
import kotlinx.coroutines.launch
import java.time.LocalDateTime

/** The train the rider is on or boards next: the first whose (delayed) arrival is still ahead (RN getCurrentTrainIndex). */
fun currentTrainIndex(route: RouteItem, now: LocalDateTime): Int {
    val index = route.trains.indexOfFirst { it.arrivalTime.plusMinutes(arrivalDelay(it).toLong()).isAfter(now) }
    return if (index == -1) route.trains.lastIndex else index
}

/** Whether the train runs north or south, judged by its whole route rather than the boarding stop (RN getTrainHeading). */
fun trainHeading(train: Train, stations: StationsRepository): Char? {
    val from = stations[train.routeStations.firstOrNull()?.stationId?.toString()]?.lat ?: return null
    val to = stations[train.routeStations.lastOrNull()?.stationId?.toString()]?.lat ?: return null
    if (train.routeStations.first().stationId == train.routeStations.last().stationId) return null
    return if (to > from) 'N' else 'S'
}

/** RN's floating action size: the start ride button's height at the font scale. */
@Composable
fun floatingButtonSize(): Dp = maxOf(59f, 55f * minOf(LocalDensity.current.fontScale, 1.2f)).dp

/** Opens the train composition sheet (accessible, bike cars) for the route's current train (train-info-button.tsx). */
@Composable
fun TrainInfoButton(route: RouteItem, stations: StationsRepository) {
    val colors = BetterRailTheme.colors
    val haptics = rememberHaptics()
    val hasWagonData = route.trains.any { it.composition?.wagons?.isNotEmpty() == true }
    var showSheet by rememberSaveable { mutableStateOf(false) }
    var showNoData by remember { mutableStateOf(false) }
    val title = stringResource(R.string.routeDetails_trainInformation)
    Surface(
        onClick = {
            if (hasWagonData) {
                Analytics.track("train_info_sheet_opened")
                haptics.perform(HapticFeedbackType.ContextClick)
                showSheet = true
            } else {
                showNoData = true
            }
        },
        shape = RoundedCornerShape(6.dp),
        color = colors.inputBackground,
        shadowElevation = 3.dp,
        modifier = Modifier.size(floatingButtonSize()).semantics { contentDescription = title },
    ) {
        Box(contentAlignment = Alignment.Center) {
            TintedIcon(Icons.Outlined.Info, colors.text, 24.dp, Modifier.alpha(if (hasWagonData) 1f else 0.4f))
        }
    }
    if (showSheet) {
        TrainInfoSheet(route.trains, currentTrainIndex(route, IsraelTime.now()), stations) { showSheet = false }
    }
    if (showNoData) {
        AlertDialog(
            onDismissRequest = { showNoData = false },
            title = { Text(title) },
            text = { Text(stringResource(R.string.routeDetails_noTrainDetails)) },
            confirmButton = { TextButton(onClick = { showNoData = false }) { Text(stringResource(R.string.common_ok)) } },
        )
    }
}

/** The composition of the route's trains, one at a time (route-details-train-info.tsx). */
@Composable
fun TrainInfoSheet(trains: List<Train>, initialIndex: Int, stations: StationsRepository, onDismiss: () -> Unit) {
    val colors = BetterRailTheme.colors
    val haptics = rememberHaptics()
    var selected by rememberSaveable { mutableIntStateOf(initialIndex.coerceIn(0, trains.lastIndex)) }
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = BetterRailTheme.colors.formSheet) {
        // Scrolls when a large font or landscape leaves too little room
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(bottom = 8.dp)) {
            if (trains.size > 1) {
                SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(top = 8.dp)) {
                    trains.forEachIndexed { index, train ->
                        SegmentedButton(
                            selected = index == selected,
                            onClick = {
                                haptics.perform(HapticFeedbackType.SegmentTick)
                                selected = index
                            },
                            shape = SegmentedButtonDefaults.itemShape(index, trains.size),
                            colors = SegmentedButtonDefaults.colors(
                                activeContainerColor = Color(0x33007AFF),
                                activeContentColor = colors.text,
                                inactiveContainerColor = colors.formSheet,
                                inactiveContentColor = colors.text,
                            ),
                            icon = {},
                        ) { Text(train.trainNumber.toString()) }
                    }
                }
            }
            // Keyed by train, so the scroll position resets when switching trains
            key(trains[selected].trainNumber) { TrainWagons(trains[selected], stations) }
        }
    }
}

@Composable
private fun TrainWagons(train: Train, stations: StationsRepository) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val language = currentLanguage()
    val haptics = rememberHaptics()
    val scope = rememberCoroutineScope()
    val sorted = train.composition?.wagons.orEmpty().sortedBy { it.position }
    // Car 1 is the front. The south end is always drawn on the left, so riders can tell which platform end the
    // accessible car (usually in the southern half) stops at.
    val frontOnRight = trainHeading(train, stations) != 'S'
    val display = if (frontOnRight) sorted.reversed() else sorted
    val scroll = rememberScrollState()
    val offsets = remember { mutableStateMapOf<Int, Int>() }
    val inset = with(LocalDensity.current) { 20.dp.roundToPx() }
    val scrollTo = { index: Int ->
        offsets[index]?.let { x ->
            haptics.perform(HapticFeedbackType.ContextClick)
            scope.launch { scroll.animateScrollTo((x - inset).coerceAtLeast(0)) }
        }
        Unit
    }
    val lastStop = train.lastStopStationId?.let { stations[it.toString()]?.name(language) }.orEmpty()

    Row(Modifier.padding(start = 20.dp, top = 16.dp, bottom = 16.dp), verticalAlignment = Alignment.CenterVertically) {
        val size = if (skin.stopNameFont != null) 19f else 14f
        Text("${train.trainNumber} ${stringResource(R.string.common_toStationName, lastStop)}", style = skin.stopName(size, FontWeight.SemiBold), color = colors.text)
    }

    if (display.isEmpty()) {
        Text(
            stringResource(R.string.routeDetails_noWagonInformationAvailable),
            style = skin.label(15f).copy(lineHeight = 22.sp),
            color = colors.label,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 24.dp),
        )
        return
    }

    // Content is drawn left to right in every language
    LaunchedEffect(Unit) { if (frontOnRight) scroll.scrollTo(scroll.maxValue) }
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
            Row(Modifier.horizontalScroll(scroll).padding(horizontal = 16.dp), verticalAlignment = Alignment.Top) {
                if (!frontOnRight) DirectionArrow("←", Modifier.padding(end = 8.dp))
                display.forEachIndexed { index, wagon ->
                    WagonItem(
                        wagon,
                        isFirst = index == 0,
                        isLast = index == display.lastIndex,
                        modifier = Modifier
                            .padding(end = if (index == display.lastIndex) 0.dp else 4.dp)
                            .onGloballyPositioned { offsets[index] = it.positionInParent().x.toInt() },
                    )
                }
                if (frontOnRight) DirectionArrow("→", Modifier.padding(start = 8.dp))
            }
        }
    }

    Divider()

    val accessibleIndex = display.indexOfFirst { it.accessible }.takeIf { it >= 0 }
    val bicycleIndex = display.indexOfFirst { it.bicycle }.takeIf { it >= 0 }
    if (accessibleIndex != null || bicycleIndex != null) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterHorizontally)) {
            accessibleIndex?.let { LegendItem("♿", stringResource(R.string.routeDetails_wheelchairAccessible)) { scrollTo(it) } }
            bicycleIndex?.let { LegendItem("🚲", stringResource(R.string.routeDetails_bicyclesAllowed)) { scrollTo(it) } }
        }
    }

    Divider()

    val cars = train.composition?.cars?.takeIf { it > 0 }
    val seats = train.composition?.seats?.takeIf { it > 0 }
    if (cars != null || seats != null) {
        Row(Modifier.fillMaxWidth().padding(top = 4.dp, bottom = 8.dp), horizontalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterHorizontally)) {
            cars?.let { Text(stringResource(R.string.routeDetails_carsCount, it.toString()), style = skin.label(14f), color = colors.text) }
            seats?.let { Text(stringResource(R.string.routeDetails_seatsCount, it.toString()), style = skin.label(14f), color = colors.text) }
        }
    }
}

@Composable
private fun WagonItem(wagon: Wagon, isFirst: Boolean, isLast: Boolean, modifier: Modifier = Modifier) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val hasFeatures = wagon.accessible || wagon.bicycle
    val shape = RoundedCornerShape(
        topStart = if (isFirst) 12.dp else 0.dp,
        bottomStart = if (isFirst) 12.dp else 0.dp,
        topEnd = if (isLast) 12.dp else 0.dp,
        bottomEnd = if (isLast) 12.dp else 0.dp,
    )
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally) {
        Text(
            wagon.position.toString(),
            style = skin.label(12f, FontWeight.SemiBold),
            color = colors.accentText,
            textAlign = TextAlign.Center,
            modifier = Modifier.width(50.dp).padding(bottom = 4.dp),
        )
        Box(
            Modifier
                .size(50.dp)
                .background(if (hasFeatures) colors.primary else colors.secondaryBackground, shape)
                .border(if (hasFeatures || isFirst || isLast) 1.5.dp else 1.dp, colors.primary, shape),
            contentAlignment = Alignment.Center,
        ) {
            if (hasFeatures) {
                Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    if (wagon.accessible) FeatureBadge("♿")
                    if (wagon.bicycle) FeatureBadge("🚲")
                }
            }
        }
    }
}

@Composable
private fun FeatureBadge(emoji: String) {
    Text(emoji, fontSize = 14.sp, modifier = Modifier.background(Color.White, RoundedCornerShape(4.dp)).padding(horizontal = 2.dp, vertical = 1.dp))
}

@Composable
private fun DirectionArrow(arrow: String, modifier: Modifier) {
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally) {
        Text(" ", style = BetterRailTheme.skin.label(12f, FontWeight.SemiBold), modifier = Modifier.padding(bottom = 4.dp))
        Box(Modifier.height(50.dp), contentAlignment = Alignment.Center) {
            Text(arrow, fontSize = 20.sp, color = BetterRailTheme.colors.accentText)
        }
    }
}

@Composable
private fun LegendItem(emoji: String, label: String, onClick: () -> Unit) {
    Column(Modifier.widthIn(min = 48.dp).clickable(onClick = onClick), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(emoji, fontSize = 16.sp)
        Text(label, style = BetterRailTheme.skin.label(13f), color = BetterRailTheme.colors.label)
    }
}

@Composable
private fun Divider() {
    Box(Modifier.fillMaxWidth().padding(vertical = 16.dp).height(1.dp).background(BetterRailTheme.colors.separator))
}

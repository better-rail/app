package com.betterrail.ui.planner

import com.betterrail.ui.status.ServiceDisruptionBanner
import com.betterrail.ui.status.ServiceStatusButton
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.ui.semantics.clearAndSetSemantics
import com.betterrail.ui.components.WideTapTarget
import androidx.activity.compose.ReportDrawn
import androidx.compose.animation.core.Animatable
import com.betterrail.PerfTrace
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.IconButton
import androidx.compose.material3.Surface
import androidx.compose.foundation.shape.RoundedCornerShape
import com.betterrail.ui.navigation.RouteDetailsKey
import com.betterrail.data.telemetry.Analytics
import com.betterrail.ui.voucher.UpcomingVoucherChip
import com.betterrail.ui.voucher.rememberUpcomingVoucher
import com.betterrail.ui.ride.RideViewModel
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import com.betterrail.ui.rememberHaptics
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.betterrail.ui.navigation.RouteListKey
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.activity.compose.LocalActivity
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.BuildConfig
import com.betterrail.R
import com.betterrail.data.routes.DateType
import com.betterrail.data.stations.Station
import com.betterrail.data.time.DateFormatting
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.components.ChangeDirectionButton
import com.betterrail.ui.components.DummyInput
import com.betterrail.ui.components.FieldLabel
import com.betterrail.ui.components.PrimaryButton
import com.betterrail.ui.components.StationCard
import com.betterrail.ui.components.ThemeBackground
import com.betterrail.ui.components.ThemeBackgroundFade
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.components.screenHeightDp
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.map.BarAction
import com.betterrail.ui.map.LocalMapLayout
import androidx.compose.runtime.rememberUpdatedState
import com.betterrail.ui.navigation.SelectionType
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.use12HourClock
import kotlinx.coroutines.launch
import java.time.LocalDateTime
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin

@Composable
fun PlannerScreen(
    onSelectStation: (SelectionType) -> Unit,
    onPrepared: (RouteListKey?) -> Unit,
    onFindRoutes: (originId: String, destinationId: String, time: LocalDateTime, dateType: DateType) -> Unit,
    onOpenSettings: () -> Unit,
    onOpenServiceStatus: () -> Unit,
    onOpenLineStatus: (lineId: String) -> Unit,
    onOpenActiveRide: (RouteDetailsKey) -> Unit,
    onOpenVoucher: (code: String) -> Unit,
    viewModel: PlannerViewModel = hiltViewModel(),
    rideViewModel: RideViewModel = hiltViewModel(),
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val ride by rideViewModel.ride.collectAsStateWithLifecycle()
    val colors = BetterRailTheme.colors
    val language = currentLanguage()
    val twelveHour = use12HourClock()
    val haptics = rememberHaptics()
    val scope = rememberCoroutineScope()
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    var showDatePicker by rememberSaveable { mutableStateOf(false) }
    var showSameStationAlert by remember { mutableStateOf(false) }

    // This screen's lifecycle is its navigation entry's: resumed only while the planner is the destination on top
    // and the app is in the foreground (and focused, in multi-window)
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { viewModel.onBackground() }
    // In this order: a date picked long ago goes back to "now" before the prefetch searches (RN `enabled: isFocused`)
    LifecycleResumeEffect(viewModel) {
        viewModel.onForeground()
        viewModel.startPrefetch()
        onPauseOrDispose { viewModel.stopPrefetch() }
    }
    // Only the app leaving the foreground (not another screen covering the planner) makes the next visit search again
    val activity = LocalActivity.current as? LifecycleOwner
    if (activity != null) LifecycleEventEffect(Lifecycle.Event.ON_STOP, lifecycleOwner = activity) { viewModel.onAppBackground() }

    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(lifecycle, viewModel) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            try {
                viewModel.preparedSearch.collect(onPrepared)
            } finally {
                onPrepared(null)
            }
        }
    }

    val swap = rememberStationSwap()
    val nudge = remember { Animatable(0f) }

    // The cards trade places once the stored plan comes back swapped, so they never show the new order early
    val flipped = swap.track(state.origin?.id, state.destination?.id)
    LaunchedEffect(flipped) { swap.animateTo(flipped) }

    val canSwap = state.origin != null && state.destination != null
    val onSwap = {
        haptics.perform(HapticFeedbackType.Confirm)
        Analytics.track("switch_stations_btn_press")
        viewModel.switchDirection()
        Unit
    }
    val upcomingVoucher = rememberUpcomingVoucher(ride.route)

    // In the map layout the map draws the planned trip's next train, and the gear moves to the strip over it
    val mapLayout = LocalMapLayout.current
    val inStrip = mapLayout?.showsStrip == true
    val openSettings by rememberUpdatedState {
        onOpenSettings()
        Analytics.track("settings_icon_pressed")
    }
    if (mapLayout != null) {
        val planned by viewModel.plannedSearch.collectAsStateWithLifecycle()
        val settingsTitle = stringResource(R.string.settings_title)
        LaunchedEffect(mapLayout, planned) { mapLayout.planned = planned }
        LifecycleStartEffect(mapLayout, inStrip, settingsTitle) {
            val owner = Any()
            if (inStrip) mapLayout.setActions(owner, listOf(BarAction("settings", settingsTitle, Icons.Outlined.Settings) { openSettings() }))
            onStopOrDispose { mapLayout.clearActions(owner) }
        }
    }

    val now = IsraelTime.now()
    val date = state.date
    val isNow = date == null
    val dateText = if (date == null) stringResource(R.string.plan_now) else DateFormatting.relative(date, now, language, twelveHour)

    Box(Modifier.fillMaxSize().background(colors.background)) {
        // Nothing to tap until the stations load, so a cold-start tap can't land on a not-yet-enabled button
        if (!state.loaded) return@Box
        // Time to full display: the planner's stations and Find button are on screen
        ReportDrawn()
        if (BuildConfig.PERF_MARKERS) {
            val traced = remember { booleanArrayOf(false) }
            SideEffect { if (!traced[0]) PerfTrace.plannerComposed().also { traced[0] = true } }
        }
        ThemeBackground(fade = ThemeBackgroundFade.Edges)
        Column(
            Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .graphicsLayer { translationX = nudge.value }
                // A sideways fling swaps the stations, as the RN FlingGestureWrapper does
                .draggable(
                    state = rememberDraggableState { },
                    orientation = Orientation.Horizontal,
                    onDragStopped = { velocity ->
                        val direction = if (rtl) -1 else 1
                        if (canSwap && abs(velocity) > 2000f && (if (velocity > 0) 1 else -1) == direction) {
                            onSwap()
                            scope.launch {
                                nudge.animateTo(direction * 30f, tween(100))
                                nudge.animateTo(0f, spring(dampingRatio = 0.5f, stiffness = 100f))
                            }
                        }
                    },
                )
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 16.dp),
        ) {
            Row(
                Modifier.fillMaxWidth().heightIn(min = 40.dp).padding(bottom = 8.dp),
                horizontalArrangement = Arrangement.End,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                ride.route?.let { rideRoute ->
                    LiveChip(onClick = {
                        Analytics.track("open_live_ride_modal_pressed")
                        onOpenActiveRide(
                            RouteDetailsKey(
                                originId = rideRoute.trains.first().originStationId.toString(),
                                destinationId = rideRoute.trains.last().destinationStationId.toString(),
                                departureTime = rideRoute.departureTime.toString(),
                                trainNumbers = rideRoute.trainNumbers,
                                viaStationId = rideRoute.viaStationId,
                            ),
                        )
                    })
                }
                upcomingVoucher?.let { voucher -> UpcomingVoucherChip(voucher) { onOpenVoucher(voucher.confirmationCode) } }
                ServiceStatusButton(onOpen = onOpenServiceStatus)
                if (!inStrip) IconButton(onClick = { openSettings() }, modifier = Modifier.size(40.dp)) {
                    TintedIcon(
                        Icons.Outlined.Settings,
                        colors.accentText.copy(alpha = 0.7f),
                        24.dp,
                        contentDescription = stringResource(R.string.settings_title),
                    )
                }
            }

            ServiceDisruptionBanner(onOpenLine = onOpenLineStatus, modifier = Modifier.padding(bottom = 12.dp))

            Text(
                stringResource(R.string.plan_title),
                style = BetterRailTheme.skin.heading(32f),
                color = colors.text,
                modifier = Modifier.padding(bottom = 3.dp),
            )

            FieldLabel(stringResource(R.string.plan_origin), Modifier.padding(bottom = 4.dp).clearAndSetSemantics { })
            SwappingCard(swap, upper = true, station = swap.stationFor(upper = true, state.origin, state.destination), language, onClick = {
                onSelectStation(swap.typeFor(upper = true))
            })

            // The RN wrapper is 65dp tall with top -30 and marginBottom -60: it takes 5dp and overlaps the card above
            val bigScreen = screenHeightDp() > 730
            Box(Modifier.fillMaxWidth().height(5.dp).zIndex(10f)) {
                Box(
                    Modifier
                        .align(Alignment.TopEnd)
                        .padding(end = if (bigScreen) 10.dp else 5.dp)
                        .wrapContentHeight(Alignment.Top, unbounded = true)
                        .offset(y = if (bigScreen) (-30).dp else (-25).dp)
                        .size(65.dp),
                    contentAlignment = Alignment.TopStart,
                ) {
                    ChangeDirectionButton(
                        onClick = if (canSwap) onSwap else null,
                        contentDescription = stringResource(R.string.plan_switchStations),
                    )
                }
            }

            FieldLabel(stringResource(R.string.plan_destination), Modifier.padding(bottom = 4.dp).clearAndSetSemantics { })
            SwappingCard(swap, upper = false, station = swap.stationFor(upper = false, state.origin, state.destination), language, onClick = {
                onSelectStation(swap.typeFor(upper = false))
            })

            FieldLabel(
                stringResource(if (state.dateType == DateType.Departure) R.string.plan_leaveAt else R.string.plan_arriveAt),
                Modifier.padding(bottom = 4.dp),
            )
            DummyInput(
                value = dateText,
                isPlaceholder = false,
                onClick = { showDatePicker = true },
                modifier = Modifier.padding(bottom = 24.dp),
            ) {
                if (!isNow) {
                    val reset = {
                        haptics.perform(HapticFeedbackType.ContextClick)
                        Analytics.track("reset_date_press")
                        viewModel.resetDate()
                    }
                    // A near miss would open the date picker under it
                    WideTapTarget(24.dp, onClick = reset) {
                        IconButton(onClick = reset, modifier = Modifier.size(24.dp)) {
                            TintedIcon(R.drawable.symbol_history, colors.text, 24.dp, contentDescription = stringResource(R.string.plan_resetTime))
                        }
                    }
                }
            }

            val sameStation = state.origin != null && state.origin?.id == state.destination?.id
            PrimaryButton(
                title = stringResource(R.string.plan_find),
                enabled = state.origin != null && state.destination != null && !sameStation,
                onDisabledClick = { if (sameStation) showSameStationAlert = true },
                onClick = {
                    val origin = state.origin ?: return@PrimaryButton
                    val destination = state.destination ?: return@PrimaryButton
                    PerfTrace.findTapped()
                    onFindRoutes(origin.id, destination.id, viewModel.requestTime(), state.dateType)
                },
            )
        }
    }

    if (showDatePicker) {
        DateTimeDialog(
            initial = state.date ?: IsraelTime.now(),
            initialType = state.dateType,
            onCancel = { showDatePicker = false },
            onDismiss = { value, type ->
                showDatePicker = false
                if (value != null) viewModel.setDate(value, type) else viewModel.setDateType(type)
            },
            onConfirm = { value, type ->
                showDatePicker = false
                viewModel.setDate(value, type)
            },
        )
    }
    if (showSameStationAlert) {
        AlertDialog(
            onDismissRequest = { showSameStationAlert = false },
            text = { Text(stringResource(R.string.routes_sameStationsMessage)) },
            confirmButton = { TextButton(onClick = { showSameStationAlert = false }) { Text(stringResource(R.string.common_ok)) } },
        )
    }
}

/**
 * The planner's two cards trading places: each card keeps its station and glides by transform
 * on a spring (stiffness 210, damping 26), its scale following a sine arc, as `use-station-swap.ts`.
 */
class StationSwap internal constructor(private val progress: Animatable<Float, *>) {
    private var flipped = false
    private var shown: Pair<String?, String?>? = null
    var upperY by mutableFloatStateOf(0f)
    var lowerY by mutableFloatStateOf(0f)
    val value get() = progress.value

    /** Flips which card shows the origin when the plan arrives reversed; same input, same answer. */
    fun track(origin: String?, destination: String?): Boolean {
        val plan = origin to destination
        val last = shown
        if (last != null && plan != last && origin != null && destination != null && plan == last.second to last.first) flipped = !flipped
        shown = plan
        return flipped
    }

    suspend fun animateTo(flipped: Boolean) {
        progress.animateTo(if (flipped) 1f else 0f, spring(dampingRatio = 26f / (2f * kotlin.math.sqrt(210f)), stiffness = 210f))
    }

    fun typeFor(upper: Boolean) = if (upper != flipped) SelectionType.Origin else SelectionType.Destination

    fun stationFor(upper: Boolean, origin: Station?, destination: Station?) =
        if (typeFor(upper) == SelectionType.Origin) origin else destination
}

@Composable
fun rememberStationSwap(): StationSwap = remember { StationSwap(Animatable(0f)) }

@Composable
private fun SwappingCard(
    swap: StationSwap,
    upper: Boolean,
    station: Station?,
    language: com.betterrail.data.stations.AppLanguage,
    onClick: () -> Unit,
) {
    Box(
        Modifier
            .padding(bottom = 16.dp)
            .onGloballyPositioned {
                if (upper) swap.upperY = it.positionInParent().y else swap.lowerY = it.positionInParent().y
            }
            .graphicsLayer {
                val p = swap.value
                val distance = swap.lowerY - swap.upperY
                val arc = sin(PI * p.coerceIn(0f, 1f)).toFloat()
                val midScale = if (upper) 0.94f else 1.02f
                translationY = p * (if (upper) 1 else -1) * distance
                scaleX = 1 + (midScale - 1) * arc
                scaleY = scaleX
            }
            .zIndex(if (upper) 1f else 0f),
    ) {
        // The cards trade places by transform only, so each says what it picks rather than leaning on the label above it
        val label = stringResource(if (swap.typeFor(upper) == SelectionType.Origin) R.string.plan_origin else R.string.plan_destination)
        StationCard(name = station?.name(language), imageUri = station?.imageUri, onClick = onClick, label = label)
    }
}

/** The green "Live" chip that opens the ride in progress (planner-screen-header.tsx). */
@Composable
private fun LiveChip(onClick: () -> Unit) {
    val colors = BetterRailTheme.colors
    Surface(
        onClick = onClick,
        shape = RoundedCornerShape(30.dp),
        color = colors.success,
        modifier = Modifier.padding(start = 8.dp),
    ) {
        Text(
            stringResource(R.string.ride_live),
            style = BetterRailTheme.skin.label(15f, FontWeight.Medium),
            color = Color.White,
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 4.dp),
        )
    }
}

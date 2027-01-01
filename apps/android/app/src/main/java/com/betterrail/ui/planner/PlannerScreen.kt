package com.betterrail.ui.planner

import com.betterrail.ui.status.ServiceStatusChip
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.ui.semantics.clearAndSetSemantics
import com.betterrail.ui.components.WideTapTarget
import androidx.activity.compose.ReportDrawn
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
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
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.windowInsetsPadding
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
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.BiasAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import com.betterrail.ui.rememberHaptics
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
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
import com.betterrail.data.stations.AppLanguage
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
import com.betterrail.ui.components.isPhoneInLandscape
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
import kotlin.math.cos
import kotlin.math.sin

@Composable
fun PlannerScreen(
    onSelectStation: (SelectionType) -> Unit,
    onPrepared: (RouteListKey?) -> Unit,
    onFindRoutes: (originId: String, destinationId: String, time: LocalDateTime, dateType: DateType) -> Unit,
    onOpenSettings: () -> Unit,
    onOpenServiceStatus: () -> Unit,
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

    val swap = remember { StationSwap() }
    val nudge = remember { Animatable(0f) }

    // The cards trade places once the stored plan comes back swapped, so they never show the new order early
    val flipped = swap.track(state.origin?.id, state.destination?.id)
    // Retarget the running spring with its current velocity when another tap reverses the cards.
    // Read progress only inside graphicsLayer so the planner doesn't recompose on every frame.
    val progress = animateFloatAsState(
        targetValue = if (flipped) 1f else 0f,
        animationSpec = spring(dampingRatio = 1f, stiffness = 100f),
        // Let the card scale settle to within a fraction of a pixel.
        visibilityThreshold = 0.001f,
        label = "Station swap",
    )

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

    val landscape = isPhoneInLandscape()
    val title: @Composable (Modifier) -> Unit = { modifier ->
        Text(stringResource(R.string.plan_title), style = BetterRailTheme.skin.heading(32f), color = colors.text, modifier = modifier)
    }
    val actions: @Composable RowScope.() -> Unit = {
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
        upcomingVoucher?.let { voucher ->
            // The last to be measured, so its time shortens before the settings button is pushed out
            UpcomingVoucherChip(voucher, Modifier.weight(1f, fill = false)) { onOpenVoucher(voucher.confirmationCode) }
        }
        if (!inStrip) IconButton(onClick = { openSettings() }, modifier = Modifier.size(40.dp)) {
            TintedIcon(
                Icons.Outlined.Settings,
                colors.accentText.copy(alpha = 0.7f),
                24.dp,
                contentDescription = stringResource(R.string.settings_title),
            )
        }
    }
    val timeLabel = stringResource(if (state.dateType == DateType.Departure) R.string.plan_leaveAt else R.string.plan_arriveAt)
    val timeInput: @Composable (Modifier) -> Unit = { modifier ->
        DummyInput(
            value = dateText,
            isPlaceholder = false,
            onClick = { showDatePicker = true },
            modifier = modifier,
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
    }
    val findButton: @Composable (Modifier) -> Unit = { modifier ->
        val sameStation = state.origin != null && state.origin?.id == state.destination?.id
        PrimaryButton(
            title = stringResource(R.string.plan_find),
            modifier = modifier,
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
                // In landscape the camera is at a side
                .windowInsetsPadding(WindowInsets.displayCutout.only(WindowInsetsSides.Horizontal))
                .padding(horizontal = 16.dp)
                .padding(bottom = 16.dp),
        ) {
            if (landscape) {
                Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                    title(Modifier.leaving(240.dp).padding(end = 16.dp))
                    Box(Modifier.weight(1f)) { ServiceStatusChip(onOpen = onOpenServiceStatus) }
                    Row(Modifier.leaving(STATUS_CHIP_MIN_WIDTH), verticalAlignment = Alignment.CenterVertically, content = actions)
                }
                val columns = Arrangement.spacedBy(16.dp)
                Row(horizontalArrangement = columns) {
                    FieldLabel(stringResource(R.string.plan_origin), Modifier.weight(1f).padding(bottom = 4.dp).clearAndSetSemantics { })
                    FieldLabel(stringResource(R.string.plan_destination), Modifier.weight(1f).padding(bottom = 4.dp).clearAndSetSemantics { })
                }
                Box(Modifier.padding(bottom = 16.dp)) {
                    Row(horizontalArrangement = columns) {
                        SwappingCard(swap, progress, flipped, first = true, state, language, onSelectStation, Modifier.weight(1f))
                        SwappingCard(swap, progress, flipped, first = false, state, language, onSelectStation, Modifier.weight(1f))
                    }
                    ChangeDirectionButton(
                        onClick = if (canSwap) onSwap else null,
                        // Higher with larger text, clear of the station's name
                        modifier = Modifier.align(BiasAlignment(0f, (1f - LocalDensity.current.fontScale).coerceIn(-1f, 0f))),
                        contentDescription = stringResource(R.string.plan_switchStations),
                        sideways = true,
                    )
                }
                FieldLabel(timeLabel, Modifier.padding(bottom = 4.dp))
                Row(horizontalArrangement = columns, verticalAlignment = Alignment.CenterVertically) {
                    timeInput(Modifier.weight(1f))
                    findButton(Modifier.weight(1f))
                }
                return@Column
            }

            Row(
                Modifier.fillMaxWidth().heightIn(min = 40.dp).padding(bottom = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                // What the others leave it, which is its icon at the least
                Box(Modifier.weight(1f)) { ServiceStatusChip(onOpen = onOpenServiceStatus) }
                Row(Modifier.leaving(STATUS_CHIP_MIN_WIDTH), verticalAlignment = Alignment.CenterVertically, content = actions)
            }
            title(Modifier.padding(bottom = 3.dp))

            FieldLabel(stringResource(R.string.plan_origin), Modifier.padding(bottom = 4.dp).clearAndSetSemantics { })
            SwappingCard(swap, progress, flipped, first = true, state, language, onSelectStation, Modifier.padding(bottom = 16.dp))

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
            SwappingCard(swap, progress, flipped, first = false, state, language, onSelectStation, Modifier.padding(bottom = 16.dp))

            FieldLabel(timeLabel, Modifier.padding(bottom = 4.dp))
            timeInput(Modifier.padding(bottom = 24.dp))
            findButton(Modifier)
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
 * Each card keeps its station when the plan reverses, as in `use-station-swap.ts`.
 */
internal class StationSwap {
    private var flipped = false
    private var shown: Pair<String?, String?>? = null
    var first by mutableStateOf(Offset.Zero)
    var second by mutableStateOf(Offset.Zero)

    /** Flips which card shows the origin when the plan arrives reversed; same input, same answer. */
    fun track(origin: String?, destination: String?): Boolean {
        val plan = origin to destination
        val last = shown
        if (last != null && plan != last && origin != null && destination != null && plan == last.second to last.first) flipped = !flipped
        shown = plan
        return flipped
    }
}

@Composable
private fun SwappingCard(
    swap: StationSwap,
    progress: State<Float>,
    flipped: Boolean,
    /** The upper card, or the one the text starts at when they're side by side */
    first: Boolean,
    state: PlannerState,
    language: AppLanguage,
    onSelectStation: (SelectionType) -> Unit,
    modifier: Modifier,
) {
    Box(
        modifier
            .onGloballyPositioned {
                if (first) swap.first = it.positionInParent() else swap.second = it.positionInParent()
            }
            .graphicsLayer {
                // As on iOS, the cards follow opposite halves of an ellipse. The larger one passes in front.
                val angle = PI * progress.value
                val travel = (1 - cos(angle)).toFloat() / 2
                val way = if (first) swap.second - swap.first else swap.first - swap.second
                val midScale = if (first) 0.94f else 1.02f
                translationX = travel * way.x
                translationY = travel * way.y
                scaleX = 1 + (midScale - 1) * sin(angle).toFloat()
                scaleY = scaleX
            }
            .zIndex(if (first) 0f else 1f),
    ) {
        // A swap keeps the same station. The role must still change for TalkBack and the picker.
        val isOrigin = first != flipped
        val station = if (isOrigin) state.origin else state.destination
        StationCard(
            name = station?.name(language),
            imageUri = station?.imageUri,
            onClick = { onSelectStation(if (isOrigin) SelectionType.Origin else SelectionType.Destination) },
            label = stringResource(if (isOrigin) R.string.plan_origin else R.string.plan_destination),
        )
    }
}

/** The status chip with only its icon: 18dp between paddings of 12dp */
private val STATUS_CHIP_MIN_WIDTH = 42.dp

/** Never so wide that less than [room] is left beside it: a Row measures a weighted child last, with what is over. */
private fun Modifier.leaving(room: Dp) = layout { measurable, constraints ->
    val maxWidth = if (constraints.hasBoundedWidth) (constraints.maxWidth - room.roundToPx()).coerceAtLeast(0) else constraints.maxWidth
    val placeable = measurable.measure(constraints.copy(minWidth = 0, maxWidth = maxWidth))
    layout(placeable.width, placeable.height) { placeable.placeRelative(0, 0) }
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

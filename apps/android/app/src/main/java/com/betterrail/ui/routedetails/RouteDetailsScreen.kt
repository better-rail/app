package com.betterrail.ui.routedetails

import androidx.compose.material.icons.filled.Info
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.res.painterResource
import androidx.compose.material.icons.Icons
import androidx.compose.foundation.layout.offset
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.DateRange
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.Icon
import androidx.compose.ui.input.nestedscroll.nestedScroll
import com.betterrail.ui.components.rememberRouteHeaderScrollBehavior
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
import androidx.compose.material3.IconButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.TooltipBox
import androidx.compose.material3.rememberTooltipState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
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
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.R
import com.betterrail.data.routes.ConnectionStatus
import com.betterrail.data.routes.Train
import com.betterrail.data.routes.acrossTheIsland
import com.betterrail.data.routes.AlternativeStations
import com.betterrail.data.routes.alternativeChangeStations
import com.betterrail.data.routes.connectionStatus
import com.betterrail.data.routes.displayedStationDelay
import com.betterrail.data.routes.cars
import com.betterrail.data.routes.model
import com.betterrail.data.routes.stationDelay
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.time.DateFormatting
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.components.ChangeDirectionButton
import com.betterrail.ui.components.FloatingDropdownMenu
import com.betterrail.ui.components.FloatingMenuItem
import com.betterrail.ui.components.HeaderGlyph
import com.betterrail.ui.components.LocalSnackbarHostState
import com.betterrail.ui.components.RouteHeader
import com.betterrail.ui.components.RouteHeaderPinRole
import com.betterrail.ui.components.ThemeBackground
import com.betterrail.ui.components.ThemeBackgroundFade
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.navigation.RouteDetailsKey
import com.betterrail.ui.routelist.AlternativeBanner
import com.betterrail.ui.navigation.SelectStationKey
import com.betterrail.ui.navigation.SelectionType
import com.betterrail.data.history.TrainHistoryKey
import com.betterrail.ui.history.TrainHistoryLine
import com.betterrail.ui.history.TrainHistorySheet
import com.betterrail.ui.routeshare.RouteShareSheet
import com.betterrail.data.links.RouteShareLink
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.use12HourClock
import kotlinx.coroutines.launch
import kotlinx.coroutines.delay
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.CapturedAnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.ui.platform.LocalConfiguration
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.betterrail.data.recurring.Trip
import com.betterrail.data.recurring.findRecurringRide
import com.betterrail.data.ride.LineState
import com.betterrail.data.ride.RideMessage
import com.betterrail.data.ride.canStartRide
import com.betterrail.data.ride.StopLineState
import com.betterrail.data.ride.isSameRoute
import com.betterrail.data.ride.rideProgressAt
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.RouteStation
import com.betterrail.data.routes.stationsOutsideJourney
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.layout.layout
import androidx.compose.foundation.ScrollState
import androidx.compose.ui.layout.positionInRoot
import kotlinx.coroutines.flow.first
import com.betterrail.data.routes.isRouteInThePast
import com.betterrail.ui.recurring.RecurringRideSheet
import com.betterrail.ui.recurring.RecurringRideTarget
import com.betterrail.ui.recurring.showRecurringRideSaved
import com.betterrail.ui.ride.LivePermissionsSheet
import com.betterrail.ui.ride.LiveRideSheet
import com.betterrail.ui.ride.RideExistsDialog
import com.betterrail.ui.ride.RideViewModel
import com.betterrail.ui.ride.StartRideButton
import com.betterrail.ui.ride.AlarmResultDialog
import com.betterrail.data.ride.epochToIsrael
import com.betterrail.data.recurring.isPastOneTimeRide
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.foundation.layout.Arrangement
import androidx.navigation3.runtime.NavKey
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.vouchers.VoucherTrain
import com.betterrail.data.vouchers.voucherTrainOf
import com.betterrail.ui.ExternalActions
import com.betterrail.ui.findActivity
import com.betterrail.ui.buses.DestinationBuses
import com.betterrail.ui.fares.FaresSheet
import com.betterrail.ui.navigation.VoucherOrderKey
import com.betterrail.ui.navigation.VoucherTicketKey
import com.betterrail.ui.traininfo.TrainInfoButton
import com.betterrail.ui.voucher.VoucherButton
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import kotlin.math.roundToInt
import androidx.compose.material3.Surface
import androidx.compose.foundation.layout.width
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.unit.Density
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.findRootCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Share
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.rememberUpdatedState
import com.betterrail.ui.map.BarAction
import com.betterrail.ui.map.LocalMapLayout
import com.betterrail.ui.map.StripStartRide
import com.betterrail.ui.traininfo.TrainInfoSheet
import com.betterrail.data.trainpictures.TrainPicture
import com.betterrail.ui.traininfo.TrainViewer
import com.betterrail.ui.traininfo.TrainViewerState
import com.betterrail.ui.traininfo.rememberTrainViewerState
import com.betterrail.ui.traininfo.currentTrainIndex
import com.betterrail.ui.traininfo.isIn

@Composable
fun RouteDetailsScreen(
    key: RouteDetailsKey,
    stations: StationsRepository,
    onBack: () -> Unit,
    onChangeStation: (SelectStationKey) -> Unit,
    onReplace: (RouteDetailsKey) -> Unit,
    onOpen: (NavKey) -> Unit,
    activeRide: Boolean = false,
    viewModel: RouteDetailsViewModel = hiltViewModel<RouteDetailsViewModel, RouteDetailsViewModel.Factory>(
        key = key.toString(),
        creationCallback = { it.create(key) },
    ),
    rideViewModel: RideViewModel = hiltViewModel(),
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val ride by rideViewModel.ride.collectAsStateWithLifecycle()
    val recurringRides by viewModel.recurringRides.collectAsStateWithLifecycle()
    val showChangeStationTip by viewModel.showChangeStationTip.collectAsStateWithLifecycle()
    val colors = BetterRailTheme.colors
    val language = currentLanguage()
    val twelveHour = use12HourClock()
    val context = LocalContext.current
    val snackbar = LocalSnackbarHostState.current
    val scope = rememberCoroutineScope()
    val haptics = rememberHaptics()
    // The last train's stops after the rider's are unfolded
    var showsLaterStops by rememberSaveable { mutableStateOf(false) }
    val contentScroll = rememberScrollState()
    val laterFold = remember(contentScroll) { LaterStopsFold(contentScroll, showsLaterStops) }
    // The pull that reveals the first train's earlier stops also unfolds those of the trains after a change, for good: the
    // rider scrolls down to them
    var showsConnectingStops by rememberSaveable { mutableStateOf(false) }
    val detent = rememberEarlierStopsDetent {
        haptics.perform(HapticFeedbackType.GestureThresholdActivate)
        showsConnectingStops = true
    }
    var menuOpen by remember { mutableStateOf(false) }
    var showPermissions by rememberSaveable { mutableStateOf(false) }
    var showRideExists by remember { mutableStateOf(false) }
    var showRecurringRide by rememberSaveable { mutableStateOf(false) }
    var showFares by rememberSaveable { mutableStateOf(false) }
    var openHistory by remember { mutableStateOf<TrainHistoryKey?>(null) }
    var shareLink by remember { mutableStateOf<RouteShareLink?>(null) }
    val alarmResult by rideViewModel.alarmResult.collectAsStateWithLifecycle()
    var rideSheetHeight by remember { mutableStateOf(0.dp) }
    val density = LocalDensity.current
    val origin = stations[key.originId]
    val destination = stations[key.destinationId]
    val name = { id: Int -> stations[id.toString()]?.name(language).orEmpty() }

    // A ride on this route has the latest data, so it's what the screen shows
    val rideRoute = ride.route?.takeIf { rideRoute -> state.route?.let { isSameRoute(rideRoute, it) } ?: activeRide }
    val route = rideRoute ?: state.route
    val isRideOnThisRoute = rideRoute != null

    // The ride's progress is derived every minute, and whenever the route or the app's foreground changes
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(route) {
        while (true) {
            now = System.currentTimeMillis()
            delay(60_000)
        }
    }
    LifecycleResumeEffect(Unit) {
        now = System.currentTimeMillis()
        rideViewModel.refreshPermissions()
        onPauseOrDispose { }
    }
    val progress = remember(route, now, isRideOnThisRoute) { if (isRideOnThisRoute && route != null) rideProgressAt(route, now) else null }

    // In the map layout the map draws this route, and route details hand it their actions for the strip over it. The
    // live ride, opened over them, keeps its own buttons.
    val mapLayout = LocalMapLayout.current
    val inStrip = !activeRide && mapLayout?.showsStrip == true
    var showTrainInfo by rememberSaveable { mutableStateOf(false) }
    val trainViewer = rememberTrainViewerState()
    // Ones that finish downloading while the rider looks wait for the next time, so the page doesn't move
    val runsLeft = LocalLayoutDirection.current == LayoutDirection.Rtl
    val trainPictures = remember(runsLeft) { viewModel.trainPictures.current(runsLeft) }
    // The current train up close where every train of the route has a picture, and the sheet with all of them otherwise
    val openTrainInfo = {
        val current = route?.let { it.trains[currentTrainIndex(it, IsraelTime.now())].trainNumber }
        if (current != null && route.trains.all { trainViewer.hasCard(it.trainNumber) }) {
            trainViewer.open(current)
        } else {
            Analytics.track("train_info_sheet_opened")
            showTrainInfo = true
        }
    }
    if (mapLayout != null) {
        DisposableEffect(mapLayout, key) { onDispose { mapLayout.routes.remove(key) } }
        LaunchedEffect(mapLayout, key, route) { if (route != null) mapLayout.routes[key] = route }
    }

    // The route is gone (e.g. the timetable changed after process death): back to the list
    LaunchedEffect(state.failed) { if (state.failed && route == null) onBack() }
    LaunchedEffect(Unit) {
        rideViewModel.events.collect {
            when (it) {
                RideMessage.StartFailed -> {
                    Analytics.track("start_live_ride_failed")
                    snackbar.showSnackbar(context.getString(R.string.ride_error))
                }
                // Another ride (an auto-start, say) began while this one waited
                RideMessage.RideExists -> showRideExists = true
                // The permissions changed since the screen last looked (e.g. a channel turned off in Settings)
                RideMessage.PermissionsNeeded -> showPermissions = true
            }
        }
    }

    // The one way into a ride, so the departure window holds however the start was reached (e.g. after Settings)
    val beginRide = { target: RouteItem ->
        val blocked = startBlockedReason(target, IsraelTime.now())
        when {
            blocked != null -> scope.launch { snackbar.showSnackbar(context.getString(blocked)) }
            ride.id != null -> showRideExists = true
            else -> {
                rideViewModel.startRide(target)
                Analytics.track("start_live_ride")
                // The count goes up once the ride started, so the prompt comes with the fourth ride (RN parity)
                if (ride.rideCount == 3) {
                    context.findActivity()?.let { activity ->
                        ExternalActions.requestStoreReview(activity) { Analytics.track("start_live_ride_in_app_review_prompt") }
                    }
                }
            }
        }
    }

    // A one-time ride whose train left is done, though not pruned yet
    val hasRecurringRide = route != null &&
        findRecurringRide(recurringRides.filterNot { isPastOneTimeRide(it) }, tripOf(key, route), route.departureTime.toLocalDate().toString()) != null

    if (mapLayout != null) {
        val owner = remember { Any() }
        val begin by rememberUpdatedState(beginRide)
        val openInfo by rememberUpdatedState(openTrainInfo)
        val blocked = route?.let { startBlockedReason(it, epochToIsrael(now)) }
        val permitted = canStartRide(ride.permissions)
        val titles = listOf(
            stringResource(R.string.menu_share),
            stringResource(R.string.routeDetails_trainInformation),
            stringResource(R.string.routes_routeActions),
            stringResource(R.string.routeDetails_addToCalendar),
            stringResource(R.string.fares_title),
            stringResource(if (hasRecurringRide) R.string.recurringRides_menuEdit else R.string.recurringRides_menuAction),
        )
        DisposableEffect(mapLayout, inStrip, route, titles, isRideOnThisRoute, ride.loading, blocked, permitted) {
            if (!inStrip) {
                mapLayout.clearActions(owner)
                return@DisposableEffect onDispose { }
            }
            val hasWagonData = route?.trains?.any { it.composition?.wagons?.isNotEmpty() == true } == true
            val actions = listOfNotNull(
                BarAction("share", titles[0], Icons.Outlined.Share, enabled = route != null) {
                    shareLink = route?.let { RouteShareLink.make(it, key.originId, key.destinationId, language, stations::get) }
                },
                BarAction("trainInfo", titles[1], Icons.Outlined.Info) {
                    haptics.perform(HapticFeedbackType.ContextClick)
                    openInfo()
                }.takeIf { hasWagonData },
                BarAction(
                    "more", titles[2], Icons.Filled.MoreVert,
                    menu = listOf(
                        BarAction("calendar", titles[3], Icons.Filled.DateRange, enabled = route != null) { route?.let { ExternalActions.addRouteToCalendar(context, it, stations) } },
                        BarAction("fares", titles[4], iconRes = R.drawable.symbol_shekel) {
                            haptics.perform(HapticFeedbackType.ContextClick)
                            showFares = true
                        },
                        BarAction("recurring", titles[5], iconRes = R.drawable.symbol_repeat, enabled = route != null) {
                            Analytics.track("recurring_ride_sheet_opened")
                            showRecurringRide = true
                        },
                    ),
                ),
            )
            // While riding this route, the live bar takes Start Ride's place
            val startRide = route?.takeUnless { isRideOnThisRoute }?.let { target ->
                StripStartRide(
                    routeId = target.id,
                    loading = ride.loading,
                    enabled = blocked == null && permitted,
                    onStart = { begin(target) },
                    onDisabledTap = {
                        Analytics.track(
                            "start_live_ride_disabled_press",
                            mapOf("reason" to if (!permitted) "Notifications disabled" else if (blocked == R.string.ride_rideInPastAlert) "Route in past" else "Route in future"),
                        )
                        if (!permitted) showPermissions = true
                        blocked?.takeIf { permitted }?.let(context::getString)
                    },
                )
            }
            mapLayout.setActions(owner, actions, startRide)
            onDispose { }
        }
        DisposableEffect(mapLayout) { onDispose { mapLayout.clearActions(owner) } }
    }

    // The open train covers it all, for TalkBack too
    val covered = if (trainViewer.trainNumber != null) Modifier.clearAndSetSemantics {} else Modifier
    Box(Modifier.fillMaxSize().then(covered).background(colors.background)) {
        ThemeBackground(fade = ThemeBackgroundFade.Uniform)
        val headerScroll = rememberRouteHeaderScrollBehavior { contentScroll.canScrollForward || contentScroll.canScrollBackward }
        Column(Modifier.fillMaxSize().nestedScroll(headerScroll.nestedScrollConnection)) {
            RouteHeader(
                origin = origin,
                destination = destination,
                language = language,
                onBack = onBack,
                activeRide = activeRide,
                scrollBehavior = headerScroll,
                pinRole = if (activeRide) null else RouteHeaderPinRole.RouteDetails,
            ) {
                // The map layout has them in the strip over the map
                if (activeRide || inStrip) return@RouteHeader
                Box {
                    IconButton(onClick = { menuOpen = true }) {
                        Icon(Icons.Filled.MoreVert, contentDescription = stringResource(R.string.routes_routeActions), tint = HeaderGlyph)
                    }
                    FloatingDropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                        FloatingMenuItem(
                            label = stringResource(R.string.menu_share),
                            icon = Icons.Filled.Share,
                            enabled = route != null,
                            onClick = {
                                menuOpen = false
                                shareLink = route?.let { RouteShareLink.make(it, key.originId, key.destinationId, language, stations::get) }
                            },
                        )
                        FloatingMenuItem(
                            label = stringResource(R.string.routeDetails_addToCalendar),
                            icon = Icons.Filled.DateRange,
                            enabled = route != null,
                            onClick = {
                                menuOpen = false
                                route?.let { ExternalActions.addRouteToCalendar(context, it, stations) }
                            },
                        )
                        FloatingMenuItem(
                            label = stringResource(R.string.fares_title),
                            iconRes = R.drawable.symbol_shekel,
                            onClick = {
                                menuOpen = false
                                haptics.perform(HapticFeedbackType.ContextClick)
                                showFares = true
                            },
                        )
                        FloatingMenuItem(
                            label = stringResource(if (hasRecurringRide) R.string.recurringRides_menuEdit else R.string.recurringRides_menuAction),
                            iconRes = R.drawable.symbol_repeat,
                            enabled = route != null,
                            onClick = {
                                menuOpen = false
                                Analytics.track("recurring_ride_sheet_opened")
                                showRecurringRide = true
                            },
                        )
                    }
                }
            }

            if (route == null) {
                Box(Modifier.fillMaxWidth().padding(top = 32.dp), contentAlignment = Alignment.TopCenter) {
                    LoadingIndicator(Modifier.size(56.dp), color = colors.dim)
                }
                return@Column
            }

            val lineStates = progress?.stations
            val firstTrain = route.trains.first()
            val earlierStations = remember(firstTrain) { stationsOutsideJourney(firstTrain).before }
            val hasConnectingStops = remember(route.trains) { route.trains.drop(1).any { stationsOutsideJourney(it).before.isNotEmpty() } }
            SideEffect { detent.pullsWithoutStops = earlierStations.isEmpty() && hasConnectingStops && !showsConnectingStops }
            Column(
                Modifier
                    .weight(1f)
                    .onGloballyPositioned { laterFold.viewportTop = it.positionInRoot().y }
                    .nestedScroll(detent.connection)
                    .verticalScroll(contentScroll),
            ) {
                if (earlierStations.isEmpty()) {
                    Spacer(Modifier.height(16.dp))
                } else {
                    EarlierStops(detent) {
                        earlierStations.forEachIndexed { i, station ->
                            OutsideStop(firstTrain, station, twelveHour, name, top = if (i == 0) LineState.Hidden else LineState.Idle)
                        }
                    }
                    EarlierStopsHint(earlierStations.size, detent.showsStops, onToggle = detent::toggle)
                }
                if (!activeRide) {
                    // Another station's train: the list's banner over its run, edge to edge as the other warnings
                    if (key.askedOriginId != null && key.askedDestinationId != null) {
                        AlternativeBanner(
                            AlternativeStations(key.originId, key.destinationId),
                            key.askedOriginId,
                            key.askedDestinationId,
                            stations,
                            language,
                            Modifier.padding(bottom = 16.dp),
                            showsWarningSign = true,
                        )
                    }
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
                }
                // The first change with other stations to pick points out its button; none during the ride, which blocks it
                val tipTarget = if (isRideOnThisRoute) null
                else route.trains.indices.toList().dropLast(1).firstOrNull { alternativeChangeStations(route.trains[it], route.trains[it + 1]).isNotEmpty() }
                LaunchedEffect(tipTarget != null) { if (tipTarget != null) viewModel.countChangeStationOpen() }
                val tipIndex = tipTarget.takeIf { showChangeStationTip }
                route.trains.forEachIndexed { index, train ->
                    val isLast = index == route.trains.lastIndex
                    TrainLeg(
                        train, twelveHour, name, lineStates, trainViewer, trainPictures,
                        isFirst = index == 0,
                        showsEarlierStops = showsConnectingStops,
                        onToggleEarlierStops = { showsConnectingStops = !showsConnectingStops },
                        isLast = isLast,
                        showsLaterStops = showsLaterStops,
                        laterFold = laterFold,
                        onOpenHistory = {
                            haptics.perform(HapticFeedbackType.ContextClick)
                            openHistory = it
                        },
                        onToggleLaterStops = {
                            haptics.perform(HapticFeedbackType.ContextClick)
                            showsLaterStops = !showsLaterStops
                        },
                    )
                    // The buses the rider can take on from where the journey ends. Below the train's later stops, "this
                    // station" would be another one.
                    if (isLast) {
                        DestinationBuses(
                            train, name(train.destinationStationId), now,
                            namesStation = showsLaterStops && remember(train) { stationsOutsideJourney(train).after.isNotEmpty() },
                        )
                    }
                    val next = route.trains.getOrNull(index + 1)
                    if (next != null) {
                        ExchangeDetails(
                            train, next, name(train.destinationStationId), language, epochToIsrael(now),
                            showTip = index == tipIndex,
                            onTipSeen = viewModel::markChangeStationTipSeen,
                        ) { ids, trainStart, same, across ->
                            // The server ride and the alarm follow the change the ride started with (RN parity)
                            if (isRideOnThisRoute) {
                                scope.launch {
                                    snackbar.showSnackbar("${context.getString(R.string.ride_changeStationBlockedTitle)}. ${context.getString(R.string.ride_changeStationBlockedMessage)}")
                                }
                                return@ExchangeDetails
                            }
                            // Any change station picked retires the tip, shown or not (iOS invalidates it the same way)
                            viewModel.markChangeStationTipSeen()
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
                if (isRideOnThisRoute) {
                    // The live ride bar covers the bottom, and grows with the alarm line and the font scale
                    Spacer(Modifier.height(rideSheetHeight + 24.dp))
                } else {
                    Spacer(Modifier.height(80.dp))
                    Spacer(Modifier.windowInsetsBottomHeight(WindowInsets.navigationBars))
                }
            }
        }

        val shown = route
        CapturedAnimatedVisibility(
            visible = shown != null && isRideOnThisRoute,
            enter = slideInVertically { it } + fadeIn(),
            exit = slideOutVertically { it } + fadeOut(),
            modifier = Modifier.align(Alignment.BottomCenter).onSizeChanged { rideSheetHeight = with(density) { it.height.toDp() } },
        ) {
          Column {
            // Train composition and vouchers matter most while riding, so their actions ride above the sheet
            if (shown != null) {
                Row(
                    Modifier.fillMaxWidth().padding(end = 16.dp, bottom = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.End),
                ) {
                    voucherTrainOf(shown)?.let { VoucherButton(VoucherTrain.of(it), onOrder = { t -> onOpen(VoucherOrderKey(t)) }, onShow = { c -> onOpen(VoucherTicketKey(c)) }) }
                    if (!inStrip) TrainInfoButton(shown, onOpen = openTrainInfo)
                }
            }
            LiveRideSheet(
                ride = ride,
                progress = progress,
                now = now,
                stations = stations,
                onStop = {
                    Analytics.track("stop_live_ride")
                    // While the ride is still starting, Stop abandons the start
                    ride.id?.let(rideViewModel::stopRide) ?: rideViewModel.cancelStart()
                    if (activeRide) onBack()
                },
                onEnableAlarm = { minutes -> rideViewModel.enableAlarm(minutes) },
                onToggleAlarmStop = { train -> rideViewModel.toggleAlarmStop(train, ride.arrivalAlarm?.leadMinutes) },
                onTurnOffAlarm = { rideViewModel.disableAlarm() },
            )
          }
        }

        val isTablet = LocalConfiguration.current.screenWidthDp > 768
        CapturedAnimatedVisibility(
            visible = shown != null && !isRideOnThisRoute && !(activeRide && isTablet),
            enter = slideInVertically { it } + fadeIn(),
            exit = slideOutVertically { it } + fadeOut(),
            modifier = Modifier.align(Alignment.BottomEnd).navigationBarsPadding().padding(end = 16.dp, bottom = 16.dp),
        ) {
            if (shown == null) return@CapturedAnimatedVisibility
            val blocked = startBlockedReason(shown, epochToIsrael(now))
            val permitted = canStartRide(ride.permissions)
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                voucherTrainOf(shown)?.let { VoucherButton(VoucherTrain.of(it), onOrder = { t -> onOpen(VoucherOrderKey(t)) }, onShow = { c -> onOpen(VoucherTicketKey(c)) }) }
                // In the map layout train information is in the strip, and Start Ride floats over the map
                if (inStrip) return@Row
                TrainInfoButton(shown, onOpen = openTrainInfo)
                StartRideButton(
                    loading = ride.loading,
                    enabled = blocked == null && permitted,
                    onClick = { beginRide(shown) },
                    onDisabledClick = {
                        Analytics.track(
                            "start_live_ride_disabled_press",
                            mapOf("reason" to if (!permitted) "Notifications disabled" else if (blocked == R.string.ride_rideInPastAlert) "Route in past" else "Route in future"),
                        )
                        when {
                            !permitted -> showPermissions = true
                            blocked != null -> scope.launch { snackbar.showSnackbar(context.getString(blocked)) }
                        }
                    },
                )
            }
        }
    }
    if (route != null) TrainViewer(trainViewer, route.trains, stations, trainPictures)

    if (showPermissions && route != null) {
        LivePermissionsSheet(
            permissions = ride.permissions,
            onRefresh = rideViewModel::refreshPermissions,
            onStartRide = {
                showPermissions = false
                beginRide(route)
            },
            onDismiss = { showPermissions = false },
        )
    }
    alarmResult?.let { AlarmResultDialog(it.result, it.leadMinutes, rideViewModel::dismissAlarmResult) }
    if (showRideExists && route != null) {
        RideExistsDialog(
            onStartNew = {
                showRideExists = false
                ride.id?.let { rideViewModel.replaceRide(it, route) }
            },
            onDismiss = { showRideExists = false },
        )
    }
    openHistory?.let { TrainHistorySheet(it, twelveHour, onDismiss = { openHistory = null }) }
    if (showFares) FaresSheet(key.originId, key.destinationId) { showFares = false }
    if (showTrainInfo && route != null) TrainInfoSheet(route.trains, currentTrainIndex(route, IsraelTime.now()), stations) { showTrainInfo = false }
    shareLink?.let { link -> RouteShareSheet(link, origin?.imageUri) { shareLink = null } }
    if (showRecurringRide && route != null) {
        RecurringRideSheet(
            onSaved = { granted -> scope.launch { showRecurringRideSaved(granted, snackbar, context) } },
            target = RecurringRideTarget.FromRoute(
                originId = key.originId.toInt(),
                destinationId = key.destinationId.toInt(),
                viaStationId = route.viaStationId?.toIntOrNull(),
                departure = route.departureTime,
            ),
            onDismiss = { showRecurringRide = false },
        )
    }
}

/** Why a ride on this route can't start now: it already arrived, or leaves more than an hour from now. */
private fun startBlockedReason(route: RouteItem, now: java.time.LocalDateTime): Int? {
    return when {
        isRouteInThePast(route.arrivalTime, route.delay, now) -> R.string.ride_rideInPastAlert
        // RN `differenceInMinutes(...) > 60`
        IsraelTime.between(now, route.departureTime.plusMinutes(route.delay.toLong())).toMinutes() > 60 -> R.string.ride_rideInFutureAlert
        else -> null
    }
}

private fun tripOf(key: RouteDetailsKey, route: RouteItem) = Trip(
    originId = key.originId.toInt(),
    destinationId = key.destinationId.toInt(),
    viaStationId = route.viaStationId?.toIntOrNull(),
    departureTime = route.departureTime.toLocalTime().format(java.time.format.DateTimeFormatter.ofPattern("HH:mm")),
)

/** Scroll only as far back as the shrinking timeline requires, starting with the first frame of the fold. */
internal fun laterStopsCollapseTarget(offset: Int, maxOffset: Int, stopsHeight: Int): Int =
    (maxOffset - stopsHeight).coerceIn(0, offset)

/** The later stops' fold and the scroll that follows it (iOS: `LaterStopsFold`). */
private class LaterStopsFold(private val scroll: ScrollState, open: Boolean) {
    val progress = Animatable(if (open) 1f else 0f)
    val showsStops by derivedStateOf { progress.value > 0f }
    var viewportTop = 0f
    /** The toggle's top, in the root like the viewport's */
    var top: Float? = null
    /** The height currently laid out, including when a second tap reverses the animation. */
    var height = 0

    suspend fun move(open: Boolean) {
        val start = progress.value
        val end = if (open) 1f else 0f
        if (start == end) return
        val from = scroll.value
        // Opened low on the screen, the fold moves up to where the stops have room
        val top = (top ?: 0f) - viewportTop
        val by = when {
            !open -> (laterStopsCollapseTarget(from, scroll.maxValue, height) - from).toFloat()
            top > scroll.viewportSize * 0.6f -> top - scroll.viewportSize * 0.42f
            else -> 0f
        }
        var interrupted = by == 0f
        fun follow(value: Float) {
            // A drag takes over. The shrinking scroll range can also move us ahead of the fold.
            interrupted = interrupted || scroll.isScrollInProgress
            if (interrupted) return
            val delta = from + by * ((value - start) / (end - start)) - scroll.value
            scroll.dispatchRawDelta(if (open) delta.coerceAtLeast(0f) else delta.coerceAtMost(0f))
        }
        progress.animateTo(end, tween(300)) { follow(value) }
        if (open && !interrupted) {
            // The last stops' room only counts once they're laid out
            withFrameNanos { }
            follow(end)
        }
    }
}

@Composable
private fun TrainLeg(
    train: Train,
    twelveHour: Boolean,
    name: (Int) -> String,
    lineStates: Map<Int, StopLineState>?,
    viewer: TrainViewerState,
    pictures: Map<String, TrainPicture>,
    /** The first train's earlier stops wait above the timeline ([EarlierStops]); a later train's unfold in it */
    isFirst: Boolean,
    showsEarlierStops: Boolean,
    onToggleEarlierStops: () -> Unit,
    /** The route's last train has the later stops */
    isLast: Boolean,
    showsLaterStops: Boolean,
    laterFold: LaterStopsFold,
    onOpenHistory: (TrainHistoryKey) -> Unit,
    onToggleLaterStops: () -> Unit,
) {
    val top = { id: Int -> lineStates?.get(id)?.top ?: LineState.Idle }
    val bottom = { id: Int -> lineStates?.get(id)?.bottom ?: LineState.Idle }
    val (earlierStations, laterStations) = remember(train) { stationsOutsideJourney(train) }
    Column {
        RouteChangeWarnings(train, name)
        if (!isFirst && earlierStations.isNotEmpty()) {
            // Unrolls from the station below, as the first train's
            AnimatedVisibility(
                visible = showsEarlierStops,
                enter = expandVertically(tween(300), expandFrom = Alignment.Bottom),
                exit = shrinkVertically(tween(300), shrinkTowards = Alignment.Bottom),
            ) {
                Column {
                    earlierStations.forEachIndexed { i, station ->
                        OutsideStop(train, station, twelveHour, name, top = if (i == 0) LineState.Hidden else LineState.Idle)
                    }
                }
            }
            EarlierStopsHint(earlierStations.size, showsEarlierStops, onToggle = onToggleEarlierStops)
        }
        StationRow(
            stationName = name(train.originStationId),
            time = DateFormatting.time(train.departureTime, twelveHour),
            delayedTime = DateFormatting.delayedTime(train.departureTime, displayedStationDelay(train, train.originStationId), twelveHour),
            platform = train.originPlatform,
            platformChanged = train.originPlatformChanged,
            top = if (earlierStations.isEmpty()) LineState.Hidden else LineState.Idle,
            bottom = train.stopStations.firstOrNull()?.let { top(it.stationId) } ?: bottom(train.destinationStationId),
            boards = BoardedTrain(
                number = train.trainNumber,
                lastStop = train.lastStopStationId?.let(name),
                lastStopChanged = train.isLastStopChanged,
                model = train.model.takeIf { !train.originCancelled && remember(train, pictures) { train.isIn(pictures) } },
                cars = remember(train) { train.cars },
                pictures = pictures,
            ),
            viewer = viewer,
        )
        train.stopStations.forEach { stop ->
            RouteStopRow(
                name(stop.stationId), DateFormatting.time(stop.departureTime, twelveHour),
                DateFormatting.delayedTime(stop.departureTime, displayedStationDelay(train, stop.stationId), twelveHour), cancelled = stop.cancelled,
                top = top(stop.stationId), bottom = bottom(stop.stationId),
            )
        }
        StationRow(
            stationName = name(train.destinationStationId),
            time = DateFormatting.time(train.arrivalTime, twelveHour),
            delayedTime = DateFormatting.delayedTime(train.arrivalTime, displayedStationDelay(train, train.destinationStationId), twelveHour),
            platform = train.destinationPlatform,
            platformChanged = train.destinationPlatformChanged,
            top = bottom(train.stopStations.lastOrNull()?.stationId ?: train.destinationStationId),
            bottom = if (isLast && laterStations.isNotEmpty()) LineState.Idle else LineState.Hidden,
        ) { TrainHistoryLine(train, twelveHour, onOpenHistory) }
        if (isLast && laterStations.isNotEmpty()) {
            LaterStopsToggle(
                laterStations.size, expanded = showsLaterStops,
                modifier = Modifier.onGloballyPositioned { laterFold.top = it.positionInRoot().y },
                onToggle = onToggleLaterStops,
            )
            LaterStops(laterFold, showsLaterStops) {
                laterStations.forEachIndexed { i, station ->
                    OutsideStop(train, station, twelveHour, name, bottom = if (i == laterStations.lastIndex) LineState.Hidden else LineState.Idle)
                }
            }
        }
    }
}

/** The last train's stops after the rider's, unrolling from the station above. */
@Composable
private fun LaterStops(fold: LaterStopsFold, shown: Boolean, stops: @Composable () -> Unit) {
    LaunchedEffect(fold, shown) { fold.move(shown) }
    if (!shown && !fold.showsStops) return
    Column(
        Modifier.clipToBounds().layout { measurable, constraints ->
            val column = measurable.measure(constraints)
            fold.height = (column.height * fold.progress.value).roundToInt()
            layout(column.width, fold.height) { column.place(0, 0) }
        },
    ) { stops() }
}

/** A station of the train's run outside the rider's part, which has a bare clock time. */
@Composable
private fun OutsideStop(
    train: Train,
    station: RouteStation,
    twelveHour: Boolean,
    name: (Int) -> String,
    top: LineState = LineState.Idle,
    bottom: LineState = LineState.Idle,
) {
    RouteStopRow(
        name(station.stationId), DateFormatting.clockTime(station.arrivalTime, twelveHour),
        DateFormatting.delayedClockTime(station.arrivalTime, displayedStationDelay(train, station.stationId), twelveHour),
        top = top, bottom = bottom, outsideJourney = true, cancelled = station.cancelled,
    )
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
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ExchangeDetails(
    first: Train,
    second: Train,
    stationName: String,
    language: AppLanguage,
    now: java.time.LocalDateTime,
    showTip: Boolean,
    onTipSeen: () -> Unit,
    onChangeStation: (ids: List<String>, trainStart: String?, same: List<String>, across: List<String>) -> Unit,
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val haptics = rememberHaptics()
    val alternatives = remember(first, second) { alternativeChangeStations(first, second) }
    val arrival = first.arrivalTime.plusMinutes(stationDelay(first, first.destinationStationId).toLong())
    val departure = second.departureTime.plusMinutes(stationDelay(second, second.originStationId).toLong())
    // The delays put the connecting train's departure at or before our arrival
    val missed = !arrival.isBefore(departure)
    val waitMinutes = if (missed) 0L else IsraelTime.between(arrival, departure).toMinutes()
    val safe = waitMinutes >= SAFE_DURATION_MINUTES
    val live = if (safe) ConnectionStatus.Unknown else connectionStatus(first, second, now)
    val across = acrossTheIsland(first.destinationStationId.toString(), first.destinationPlatform, second.originPlatform)
    val warningAmber = if (colors.isDark) Color(0xFFFFD60A) else Color(0xFF9A5800)
    val formatted = DateFormatting.plainDuration(waitMinutes, language)
    // Hebrew attaches כ with a hyphen before digits ("כ-5 דקות") but directly before words
    val waitText = if (language == AppLanguage.Hebrew && formatted.firstOrNull()?.isDigit() == true) "-$formatted" else formatted

    Row(Modifier.fillMaxWidth().background(colors.secondaryLighter).padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
        // Many riders never find the button: a one-time tooltip points it out (iOS: ChangeStationTip)
        val tipState = rememberTooltipState(isPersistent = true)
        // Only while the whole button is in view, clear of the floating ride buttons at the bottom
        var inView by remember { mutableStateOf(false) }
        var trackedShown by remember { mutableStateOf(false) }
        // A tap outside hides it until the next open, as iOS's popover; Close retires it for good
        var hiddenUntilNextOpen by remember { mutableStateOf(false) }
        val density = LocalDensity.current
        val bottomReserve = with(density) { 96.dp.toPx() } + WindowInsets.navigationBars.getBottom(density)
        LaunchedEffect(showTip, inView, hiddenUntilNextOpen) {
            if (showTip && inView && !hiddenUntilNextOpen) {
                // After the screen's enter transition or the scroll settles, so the tooltip anchors where the button rests
                delay(500)
                if (!trackedShown) {
                    trackedShown = true
                    Analytics.track("change_station_tip_shown")
                }
                tipState.show()
            }
        }
        // The bubble is a fixed width, so its position and the caret under the button's centre are known up front
        var buttonCenterX by remember { mutableStateOf(0f) }
        val windowWidth = LocalWindowInfo.current.containerSize.width
        val tipMargin = with(density) { 12.dp.toPx() }
        val tipWidth = minOf(with(density) { 360.dp.toPx() }, windowWidth - 2 * tipMargin)
        val tipX = (buttonCenterX - tipWidth / 2).coerceIn(tipMargin, maxOf(tipMargin, windowWidth - tipWidth - tipMargin))
        val tipSpacing = with(density) { 4.dp.roundToPx() }
        val tipPosition = remember(tipX, tipSpacing) {
            object : PopupPositionProvider {
                override fun calculatePosition(
                    anchorBounds: IntRect,
                    windowSize: IntSize,
                    layoutDirection: LayoutDirection,
                    popupContentSize: IntSize,
                ) = IntOffset(tipX.roundToInt(), anchorBounds.top - popupContentSize.height - tipSpacing)
            }
        }
        val tipColor = if (colors.isDark) colors.inputBackground else colors.secondaryBackground
        TooltipBox(
            positionProvider = tipPosition,
            tooltip = {
                // Styled after iOS's TipKit popover: title, hint and a close button, its caret under the button
                Surface(
                    shape = remember(buttonCenterX, tipX) { TipBubbleShape(caretCenterX = buttonCenterX - tipX) },
                    color = tipColor,
                    shadowElevation = 8.dp,
                    modifier = Modifier.width(with(density) { tipWidth.toDp() }),
                ) {
                    Row(
                        verticalAlignment = Alignment.Top,
                        modifier = Modifier.padding(start = 16.dp, end = 4.dp, top = 12.dp, bottom = 12.dp + TipBubbleShape.CaretHeight),
                    ) {
                        Column(Modifier.weight(1f).padding(end = 4.dp)) {
                            Text(stringResource(R.string.routeDetails_changeStation), style = skin.subheading(16f), color = colors.text)
                            Text(
                                stringResource(R.string.routeDetails_changeStationHint),
                                style = skin.label(14f),
                                color = colors.label,
                                modifier = Modifier.padding(top = 2.dp),
                            )
                        }
                        IconButton(
                            onClick = {
                                Analytics.track("change_station_tip_dismissed")
                                tipState.dismiss()
                                onTipSeen()
                            },
                            modifier = Modifier.size(32.dp).offset(y = (-4).dp),
                        ) {
                            Icon(Icons.Default.Close, stringResource(R.string.common_close), tint = colors.label, modifier = Modifier.size(18.dp))
                        }
                    }
                }
            },
            state = tipState,
            onDismissRequest = {
                tipState.dismiss()
                hiddenUntilNextOpen = true
            },
            hasAction = true,
            enableUserInput = false,
            modifier = Modifier.padding(end = 8.dp).onGloballyPositioned { coordinates ->
                val bounds = coordinates.boundsInWindow()
                val windowHeight = coordinates.findRootCoordinates().size.height
                buttonCenterX = coordinates.positionInWindow().x + coordinates.size.width / 2f
                inView = showTip && bounds.height >= coordinates.size.height - 1 && bounds.bottom <= windowHeight - bottomReserve
            },
        ) {
            ChangeDirectionButton(
                onClick = if (alternatives.isEmpty()) null else {
                    {
                        haptics.perform(HapticFeedbackType.ContextClick)
                        Analytics.track("change_station_btn_press", mapOf("tip_shown" to trackedShown))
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
                modifier = Modifier.rotate(90f).scale(0.95f),
            )
        }
        Column(Modifier.weight(1f)) {
            Text("${stringResource(R.string.routeDetails_changeAt)}$stationName", style = skin.subheading(18f), color = colors.text, modifier = Modifier.padding(bottom = 4.dp))
            InfoRow(
                painterResource(R.drawable.ic_important),
                if (first.destinationPlatform == second.originPlatform) "${stringResource(R.string.routeDetails_platformStay)} ${first.destinationPlatform}"
                else "${stringResource(R.string.routeDetails_platformChange)} ${second.originPlatform}",
            )
            if (across) InfoRow(painterResource(R.drawable.ic_walking), stringResource(R.string.routeDetails_acrossPlatform))
            if (!missed && live == ConnectionStatus.Unknown) InfoRow(painterResource(R.drawable.ic_clock), stringResource(R.string.routeDetails_waitingTime, waitText))
            if (live == ConnectionStatus.StillAtStation) {
                InfoRow(rememberVectorPainter(Icons.Filled.Info), stringResource(R.string.routeDetails_connectionStillAtStation), tint = warningAmber, bold = true)
            }
            if (!safe && live != ConnectionStatus.StillAtStation) {
                val text = when {
                    live == ConnectionStatus.Left -> R.string.routeDetails_connectionLeft
                    missed -> R.string.routeDetails_missedChange
                    else -> R.string.routeDetails_unsafeChange
                }
                InfoRow(rememberVectorPainter(Icons.Filled.Info), stringResource(text), tint = colors.error, bold = true)
            }
        }
    }
}

@Composable
private fun InfoRow(icon: Painter, text: String, tint: Color? = null, bold: Boolean = false) {
    val colors = BetterRailTheme.colors
    Row(Modifier.padding(bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        TintedIcon(icon, tint, 25.dp, Modifier.padding(end = 5.dp))
        Text(text, style = BetterRailTheme.skin.label(16f, if (bold) FontWeight.Bold else FontWeight.Normal), color = tint ?: colors.text)
    }
}

/** A rounded card with a caret at its bottom edge, under [caretCenterX] (px from the card's left edge). */
private class TipBubbleShape(private val caretCenterX: Float) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val radius = with(density) { 16.dp.toPx() }
        val caretWidth = with(density) { 18.dp.toPx() }
        val caretHeight = with(density) { CaretHeight.toPx() }
        val bodyHeight = size.height - caretHeight
        val center = caretCenterX.coerceIn(radius + caretWidth / 2, size.width - radius - caretWidth / 2)
        val path = Path().apply {
            addRoundRect(RoundRect(0f, 0f, size.width, bodyHeight, CornerRadius(radius)))
            // Overlaps the card by a pixel, so no seam shows where they meet
            moveTo(center - caretWidth / 2, bodyHeight - 1f)
            lineTo(center, size.height)
            lineTo(center + caretWidth / 2, bodyHeight - 1f)
            close()
        }
        return Outline.Generic(path)
    }

    companion object {
        val CaretHeight = 8.dp
    }
}

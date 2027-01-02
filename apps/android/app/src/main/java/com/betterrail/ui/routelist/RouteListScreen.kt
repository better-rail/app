package com.betterrail.ui.routelist

import android.os.Build
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.animation.core.animate
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.MutableTransitionState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.slideInVertically
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.DateRange
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Icon
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import com.betterrail.ui.components.LoadingIndicator
import com.betterrail.ui.components.rememberRouteHeaderScrollBehavior
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.IconButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.VerticalDivider
import androidx.compose.runtime.Composable
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import com.betterrail.ui.rememberHaptics
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import com.betterrail.ui.status.RouteListDisruptionCard
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.data.ride.currentDelay
import com.betterrail.data.ride.epochMs
import com.betterrail.data.ride.isOnRideTrains
import com.betterrail.ui.ride.RideViewModel
import com.betterrail.R
import com.betterrail.data.routes.AlternativeStations
import com.betterrail.data.routes.ReplacedStations
import com.betterrail.data.routes.DateType
import java.time.LocalDateTime
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.RouteListItem
import com.betterrail.data.routes.ResultType
import com.betterrail.data.routes.endsAlternativeGroup
import com.betterrail.data.routes.initialScrollIndex
import com.betterrail.data.routes.isRouteInThePast
import com.betterrail.data.routes.replacedStations
import com.betterrail.data.routes.scrollAnchor
import com.betterrail.data.routes.showsDashedLines
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.time.DateFormatting
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.components.FilterActiveAmber
import com.betterrail.ui.components.FloatingDropdownMenu
import com.betterrail.ui.components.FloatingMenuItem
import com.betterrail.ui.components.HeaderGlyph
import com.betterrail.ui.components.rememberFloatingMenuColors
import com.betterrail.ui.components.RouteCard
import com.betterrail.ui.components.alternativeRowDivider
import com.betterrail.ui.components.alternativeRowSurface
import com.betterrail.ui.components.RouteHeader
import com.betterrail.ui.components.RouteHeaderPinRole
import com.betterrail.ui.components.ThemeBackground
import com.betterrail.ui.components.ThemeBackgroundFade
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.navigation.RouteListKey
import com.betterrail.ui.navigation.SelectionType
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.use12HourClock
import kotlinx.coroutines.launch
import kotlinx.coroutines.delay
import androidx.lifecycle.repeatOnLifecycle
import androidx.compose.runtime.rememberCoroutineScope
import com.betterrail.ui.components.LocalSnackbarHostState
import com.betterrail.ui.components.PressPosition
import com.betterrail.ui.components.menuOffset
import com.betterrail.ui.components.trackPress
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.telemetry.FeatureFlags
import com.betterrail.data.telemetry.FlagKeys
import com.betterrail.data.vouchers.findRouteVoucher
import com.betterrail.ui.ExternalActions
import com.betterrail.ui.fares.FaresSheet
import com.betterrail.ui.routeshare.RouteShareSheet
import com.betterrail.data.links.RouteShareLink
import com.betterrail.ui.voucher.VouchersViewModel
import com.betterrail.ui.voucher.voucherTitle

private val DATE_HEADER_HEIGHT = 40.dp
private val ALTERNATIVE_CORNER = 16.dp
private val ALTERNATIVE_BORDER = 2.dp

@Composable
fun RouteListScreen(
    key: RouteListKey,
    stations: StationsRepository,
    onBack: () -> Unit,
    onSelectStation: (SelectionType) -> Unit,
    onOpenRoute: (RouteItem) -> Unit,
    onStationsChanged: (originId: String, destinationId: String) -> Unit,
    onOpenLine: (lineId: String) -> Unit,
    onOpenStations: () -> Unit,
    viewModel: RouteListViewModel = hiltViewModel<RouteListViewModel, RouteListViewModel.Factory>(
        key = key.toString(),
        creationCallback = { it.create(key) },
    ),
    rideViewModel: RideViewModel = hiltViewModel(),
) {
    val ui by viewModel.ui.collectAsStateWithLifecycle()
    val rideRoute = rideViewModel.ride.collectAsStateWithLifecycle().value.route
    val colors = BetterRailTheme.colors
    val language = currentLanguage()
    val context = LocalContext.current
    val haptics = rememberHaptics()
    val origin = stations[key.originId]
    val destination = stations[key.destinationId]
    var showFilter by rememberSaveable { mutableStateOf(false) }
    var showFares by rememberSaveable { mutableStateOf(false) }
    var showTrainInfoPrompt by rememberSaveable { mutableStateOf(false) }
    var menuOpen by remember { mutableStateOf(false) }
    var shareLink by remember { mutableStateOf<RouteShareLink?>(null) }
    val flags by FeatureFlags.state.collectAsStateWithLifecycle()
    val snackbar = LocalSnackbarHostState.current
    val scope = rememberCoroutineScope()
    val density = LocalDensity.current
    var disruptionCardHeight by remember { mutableStateOf(0.dp) }

    // Once, after the second search, behind the "show-train-info-prompt" flag; after the push transition settles
    val promptDue = flags.isOn(FlagKeys.SHOW_TRAIN_INFO_PROMPT) && ui.settings.trainSearchCount >= 2 && !ui.settings.seenTrainInfoPrompt && ui.status == LoadStatus.Loaded
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(promptDue, lifecycle) {
        if (!promptDue) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            delay(600)
            viewModel.markTrainInfoPromptSeen()
            showTrainInfoPrompt = true
        }
    }
    // A website link to a trip opens its route details once the day loads
    LaunchedEffect(lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { viewModel.openTrip.collect(onOpenRoute) }
    }

    val headerScroll = rememberRouteHeaderScrollBehavior { true }
    // The empty, loading and error states don't scroll, so nothing else could bring the station pills back
    val showsList = ui.data.isNotEmpty()
    // A preloaded list is composed at CREATED. Count it only when the rider opens it.
    LifecycleStartEffect(viewModel, ui.status) {
        if (ui.status == LoadStatus.Loaded) viewModel.firstRowsShown() else viewModel.listOpened()
        onStopOrDispose { }
    }
    LaunchedEffect(showsList) {
        if (!showsList) animate(headerScroll.state.heightOffset, 0f) { value, _ -> headerScroll.state.heightOffset = value }
    }
    Column(Modifier.fillMaxSize().background(colors.background).nestedScroll(headerScroll.nestedScrollConnection)) {
        RouteHeader(
            origin = origin,
            destination = destination,
            language = language,
            onBack = onBack,
            editable = true,
            scrollBehavior = headerScroll,
            pinRole = RouteHeaderPinRole.RouteList,
            onOriginClick = { onSelectStation(SelectionType.Origin) },
            onDestinationClick = { onSelectStation(SelectionType.Destination) },
            onSwap = {
                haptics.perform(HapticFeedbackType.Confirm)
                // This list's own stations swap (and the planner follows), whatever the planner held since
                viewModel.switchDirection(key.originId, key.destinationId)
                onStationsChanged(key.destinationId, key.originId)
            },
        ) {
            IconButton(onClick = {
                val added = viewModel.toggleFavorite()
                haptics.perform(if (added) HapticFeedbackType.Confirm else HapticFeedbackType.ContextClick)
                Analytics.track(if (added) "favorite_route_added" else "favorite_route_removed")
                if (added) scope.launch { snackbar.showSnackbar(context.getString(R.string.favorites_added)) }
            }) {
                Icon(
                    if (ui.isFavorite) Icons.Filled.Star else ImageVector.vectorResource(R.drawable.ic_shortcut_star),
                    contentDescription = stringResource(R.string.favorites_title),
                    tint = if (ui.isFavorite) colors.yellow.copy(alpha = 0.75f) else HeaderGlyph,
                )
            }
            Box {
                val filterCount = ui.settings.activeFilterCount
                IconButton(onClick = { menuOpen = true }) {
                    Icon(
                        Icons.Filled.MoreVert,
                        contentDescription = stringResource(R.string.routes_routeActions),
                        tint = if (filterCount > 0) FilterActiveAmber else HeaderGlyph,
                    )
                }
                FloatingDropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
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
                        label = stringResource(R.string.station_info),
                        icon = Icons.Outlined.Info,
                        onClick = {
                            menuOpen = false
                            haptics.perform(HapticFeedbackType.ContextClick)
                            Analytics.track("route_stations_opened", mapOf("source" to "route_list"))
                            onOpenStations()
                        },
                    )
                    FloatingMenuItem(
                        label = stringResource(R.string.routes_filter),
                        iconRes = R.drawable.symbol_filter_list,
                        iconTint = if (filterCount > 0) colors.voucherText else null,
                        badge = filterCount.takeIf { it > 0 }?.toString(),
                        onClick = {
                            menuOpen = false
                            showFilter = true
                        },
                    )
                }
            }
        }

        Box(Modifier.weight(1f).fillMaxWidth()) {
            ThemeBackground(fade = ThemeBackgroundFade.None)
            when {
                ui.data.isNotEmpty() -> RouteList(ui, key, language, rideRoute, stations, viewModel::loadNextDay, footerInset = disruptionCardHeight, onOpenRoute = {
                    viewModel.opening(it)
                    onOpenRoute(it)
                }, onShare = { route ->
                    // Another station's train is shared with the stations it runs between
                    val alternative = route.alternative
                    shareLink = RouteShareLink.make(route, alternative?.originId ?: key.originId, alternative?.destinationId ?: key.destinationId, language, stations::get)
                })
                ui.status == LoadStatus.Loading -> LoadingIndicator(Modifier.align(Alignment.TopCenter).padding(top = 32.dp).size(56.dp), color = colors.dim)
                ui.allData.isNotEmpty() -> FilteredMessage(ui, viewModel)
                ui.status == LoadStatus.NotFound -> Message(R.string.routes_noTrainsFound)
                ui.status == LoadStatus.NoInternet -> Message(R.string.routes_noInternetConnection, onRetry = viewModel::retry)
                ui.status == LoadStatus.RequestError -> Message(R.string.routes_routesError, onRetry = viewModel::retry)
            }
            // A disruption on this route's lines floats over the list's foot, above the date warning
            // and the list's foot makes room for it; empty, the box measures nothing
            Box(Modifier.align(Alignment.BottomCenter).onSizeChanged { disruptionCardHeight = with(density) { it.height.toDp() } }) {
                RouteListDisruptionCard(
                    originId = key.originId,
                    destinationId = key.destinationId,
                    onOpenLine = onOpenLine,
                    modifier = Modifier.padding(bottom = if (ui.warning == null && !ui.showsFallback) 12.dp + navigationBarsBottom() else 12.dp),
                )
            }
        }

        if (ui.showsFallback) {
            WarningBanner(stringResource(R.string.routes_fallbackTitle), stringResource(R.string.routes_fallbackMessage), atBottom = ui.warning == null)
        }
        ui.warning?.let { warning -> androidx.compose.runtime.key(warning) { DateWarningBanner(warning, language) } }
    }

    if (showFares) FaresSheet(key.originId, key.destinationId) { showFares = false }
    shareLink?.let { link -> RouteShareSheet(link, origin?.imageUri) { shareLink = null } }
    if (showTrainInfoPrompt) {
        TrainInfoPromptSheet(
            showHeader = ui.settings.showRouteCardHeader,
            onSelect = viewModel::setShowRouteCardHeader,
            onDismiss = { showTrainInfoPrompt = false },
        )
    }
    if (showFilter) {
        FilterSheet(
            hideSlowTrains = ui.settings.hideSlowTrains,
            maxChanges = ui.settings.maxChanges,
            onHideSlowTrains = { viewModel.setHideSlowTrains(it) },
            onMaxChanges = { viewModel.setMaxChanges(it) },
            onDismiss = { showFilter = false },
        )
    }
}

@Composable
internal fun RouteList(
    ui: RouteListUi,
    key: RouteListKey,
    language: AppLanguage,
    rideRoute: RouteItem?,
    stations: StationsRepository,
    onLoadNextDay: () -> Unit,
    /** Room under the last row for the card floating over the list's foot */
    footerInset: Dp = 0.dp,
    onOpenRoute: (RouteItem) -> Unit,
    onShare: (RouteItem) -> Unit,
    vouchersViewModel: VouchersViewModel = hiltViewModel(),
) {
    val requestedTime = remember(key.time) { LocalDateTime.parse(key.time) }
    val dateType = DateType.entries.firstOrNull { it.value == key.dateType } ?: DateType.Departure
    val colors = BetterRailTheme.colors
    val vouchers by vouchersViewModel.all.collectAsStateWithLifecycle()
    val voucherLabel = voucherTitle(key.originId.toIntOrNull() ?: 0)
    val context = LocalContext.current
    val density = LocalDensity.current
    val data = ui.data
    val today = IsraelTime.now().toLocalDate()
    // Trains from the evening before, still running after midnight, sit above the searched day
    val searchedDay = requestedTime.toLocalDate()
    // Opens on the train closest to the requested time
    val initialIndex = remember { initialScrollIndex(data, requestedTime, dateType) ?: 0 }
    val stickyOffset = with(density) { DATE_HEADER_HEIGHT.roundToPx() }
    val topPadding = with(density) { 16.dp.roundToPx() }
    // Another station's trains share one unified, warm-tinted card per run framed in the app's warning orange, so
    // riders notice them
    val rowSurface = alternativeRowSurface(colors)
    val rowDivider = alternativeRowDivider(colors)
    // The target row sits at the very top of the list, below a later day's pinned date header
    fun scrollOffsetFor(index: Int): Int {
        // A run's header is on its first train's day
        val item = data.getOrNull(index).let { if (it is RouteListItem.AlternativeHeader) data.getOrNull(index + 1) else it }
        val underSticky = item is RouteListItem.Route && item.route.trains[0].departureTime.toLocalDate().let { it != today && it >= searchedDay }
        return topPadding - if (underSticky) stickyOffset else 0
    }
    val listState = rememberLazyListState(initialFirstVisibleItemIndex = initialIndex, initialFirstVisibleItemScrollOffset = scrollOffsetFor(initialIndex))
    val topRoute = rememberTopRouteIndex(data, listState)
    val hourEntries = hourIndexEntries(data, topRoute, searchedDay)
    // A fast scroller only pays off on a long list
    val showHourIndex = hourEntries.size >= 4
    val showHeader = ui.settings.showRouteCardHeader
    val now = rememberClock()
    val nowMs = now.epochMs()
    val dashedLines = remember(data, ui.settings.hideSlowTrains, nowMs) {
        showsDashedLines(data, ui.settings.hideSlowTrains) { currentDelay(it, nowMs) }
    }
    val twelveHour = use12HourClock()
    // The list stays put across filter changes, so re-anchor on the closest train
    var firstFilter by remember { mutableStateOf(true) }
    LaunchedEffect(ui.settings.hideSlowTrains, ui.settings.maxChanges) {
        if (firstFilter) { firstFilter = false; return@LaunchedEffect }
        initialScrollIndex(data, requestedTime, dateType)?.let { listState.animateScrollToItem(it, scrollOffsetFor(it)) }
    }

    Box(Modifier.fillMaxSize()) {
        LazyColumn(
            state = listState,
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(
                top = 16.dp,
                start = 12.dp,
                end = 12.dp,
                bottom = 12.dp + maxOf(navigationBarsBottom(), footerInset),
            ),
        ) {
            data.forEachIndexed { index, item ->
                when (item) {
                    is RouteListItem.DateHeader -> {
                        val text = DateFormatting.dayHeader(item.date, language)
                        // Later days pin their date over the list; today's and the evening before's scroll away
                        if (item.date == today || item.date < searchedDay) item(key = "date-${item.date}", contentType = "date") { DateHeader(text, pinned = false) }
                        else stickyHeader(key = "date-${item.date}", contentType = "date") { DateHeader(text, pinned = true) }
                    }
                    is RouteListItem.AlternativeHeader -> {
                        // A run always starts with its first train, which keys the header
                        val first = (data.getOrNull(index + 1) as? RouteListItem.Route)?.route?.id ?: index.toString()
                        item(key = "alternative-$first", contentType = "alternative") {
                            AlternativeRunHeader(item.stations, key.originId, key.destinationId, stations, language, rowSurface, colors.voucherBorder, Modifier.animateItem())
                        }
                    }
                    is RouteListItem.Route -> item(key = item.route.id, contentType = "route") {
                        val route = item.route
                        val alternative = route.alternative
                        // Composed from the first long press on, so its dismiss animation still plays
                        var menu by remember { mutableStateOf<Boolean?>(null) }
                        val press = remember { PressPosition() }
                        val isFirstInGroup = alternative != null && data.getOrNull(index - 1) is RouteListItem.AlternativeHeader
                        val placement = if (alternative == null) {
                            Modifier.padding(bottom = 12.dp)
                        } else {
                            Modifier.alternativeSegment(
                                surface = rowSurface,
                                border = colors.voucherBorder,
                                divider = rowDivider,
                                first = isFirstInGroup,
                                last = endsAlternativeGroup(data, index),
                            )
                        }
                        Box(Modifier.animateItem().then(placement).trackPress(press)) {
                            RouteCard(
                                route = route,
                                twelveHour = twelveHour,
                                showDashedLines = dashedLines,
                                showHeader = showHeader,
                                hideSlowTrains = ui.settings.hideSlowTrains,
                                isPast = isRouteInThePast(route, now),
                                delay = currentDelay(route, nowMs),
                                onClick = { onOpenRoute(route) },
                                onLongClick = { menu = true },
                                isActiveRide = isOnRideTrains(rideRoute, route),
                                voucherLabel = voucherLabel.takeIf { vouchers?.let { findRouteVoucher(it, route) } != null },
                                grouped = alternative != null,
                            )
                            if (menu != null) {
                                RouteActionPillMenu(
                                    expanded = menu == true,
                                    offset = press.menuOffset(),
                                    onDismiss = { menu = false },
                                    onAddToCalendar = {
                                        menu = false
                                        ExternalActions.addRouteToCalendar(context, route, stations)
                                    },
                                    onShare = {
                                        menu = false
                                        onShare(route)
                                    },
                                )
                            }
                        }
                    }
                }
            }
            item(key = "footer") {
                val next = ui.nextDay
                if (next != null) NextDayButton(DateFormatting.dayHeader(next.toLocalDate(), language), ui.loadingNextDay, onLoadNextDay)
            }
        }
        if (showHourIndex) {
            val topHour = remember(data, topRoute) {
                derivedStateOf {
                    val departure = (data.getOrNull(topRoute.value) as? RouteListItem.Route)?.route?.trains?.get(0)?.departureTime
                    // The evening before isn't on the index
                    if (departure == null || departure.toLocalDate() < searchedDay) -1 else departure.hour
                }
            }
            // Keeps the date header (and a run's header) in view when jumping to the first train of a day (or of a run)
            fun jumpTarget(entry: HourIndexEntry) = scrollAnchor(data, entry.index)
            HourScroller(
                data = data,
                listState = listState,
                topRoute = topRoute,
                entries = hourEntries,
                topHour = topHour,
                onSelect = { entry ->
                    val target = jumpTarget(entry)
                    listState.requestScrollToItem(target, scrollOffsetFor(target))
                },
                modifier = Modifier.fillMaxSize().padding(bottom = navigationBarsBottom()),
            )
        }
    }
}

/** Floating action pill for route long-press actions, with lifted contrast over dark route cards. */
@Composable
private fun RouteActionPillMenu(
    expanded: Boolean,
    offset: DpOffset,
    onDismiss: () -> Unit,
    onAddToCalendar: () -> Unit,
    onShare: () -> Unit,
) {
    val colors = BetterRailTheme.colors
    val style = rememberFloatingMenuColors()

    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismiss,
        offset = offset,
        shape = CircleShape,
        containerColor = style.container,
        shadowElevation = 10.dp,
        border = BorderStroke(1.dp, style.border),
    ) {
        Row(
            Modifier.padding(horizontal = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            PillMenuAction(Icons.Filled.DateRange, stringResource(R.string.routeDetails_addToCalendar), style.iconTint, onAddToCalendar)
            VerticalDivider(Modifier.height(22.dp), color = colors.separator)
            PillMenuAction(Icons.Filled.Share, stringResource(R.string.menu_share), style.iconTint, onShare)
        }
    }
}

@Composable
private fun PillMenuAction(icon: ImageVector, label: String, iconTint: Color, onClick: () -> Unit) {
    val colors = BetterRailTheme.colors
    Row(
        Modifier
            .clip(CircleShape)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(icon, contentDescription = null, tint = iconTint, modifier = Modifier.size(18.dp))
        Text(label, style = BetterRailTheme.skin.label(14f, FontWeight.Medium), color = colors.text, maxLines = 1, softWrap = false)
    }
}

/** Israel time, ticking every 30 s while the screen is started, so departed trains grey out on their own. */
@Composable
private fun rememberClock(): java.time.LocalDateTime {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val now by androidx.compose.runtime.produceState(IsraelTime.now(), lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                value = IsraelTime.now()
                delay(30_000)
            }
        }
    }
    return now
}

@Composable
private fun navigationBarsBottom() = with(LocalDensity.current) {
    WindowInsets.navigationBars.getBottom(this).toDp()
}

@Composable
private fun DateHeader(text: String, pinned: Boolean) {
    val colors = BetterRailTheme.colors
    Row(
        // A pinned date covers the cards that scroll under it; one that scrolls with them lets the theme's background art show through
        Modifier.fillMaxWidth().height(DATE_HEADER_HEIGHT).background(if (pinned) colors.background else Color.Transparent),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(text, style = BetterRailTheme.skin.heading(16f, FontWeight.Normal), color = colors.accentText)
    }
}

/** Which slice of a run's frame a row draws: the header and each train are separate list items. */
private enum class FrameSlice { Top, Middle, Bottom }

/**
 * Draws one row's slice of a run's outer orange frame on top of its content, plus an optional inset top divider.
 * Each slice stretches the rounded border past the edges other rows own and clips it to itself, so the banner and
 * rows join seamlessly into one unified card.
 */
private fun Modifier.alternativeFrame(
    slice: FrameSlice,
    border: Color,
    divider: Color? = null,
): Modifier = drawWithContent {
    drawContent()
    val stroke = ALTERNATIVE_BORDER.toPx()
    val radius = ALTERNATIVE_CORNER.toPx()
    val overflow = radius + stroke
    val frameTop = if (slice == FrameSlice.Top) 0f else -overflow
    val frameBottom = if (slice == FrameSlice.Bottom) size.height else size.height + overflow
    clipRect {
        if (divider != null) {
            val inset = 18.dp.toPx()
            val y = 0.25.dp.toPx()
            drawLine(divider, Offset(inset, y), Offset(size.width - inset, y), strokeWidth = 0.5.dp.toPx())
        }
        drawRoundRect(
            color = border,
            topLeft = Offset(stroke / 2, frameTop + stroke / 2),
            size = Size(size.width - stroke, frameBottom - frameTop - stroke),
            cornerRadius = CornerRadius(radius - stroke / 2),
            style = Stroke(stroke),
        )
    }
}

/**
 * The whole run card's faint shadow, as subtle as a regular card's: each row draws it for the card's full rounded
 * outline, clipped to its own band widened outward only on the card's outer edges, so the rows' shadows meet without
 * seams. Drawn ahead of the row's clip; hardware canvases render shadow layers from API 28.
 */
private fun Modifier.alternativeShadow(slice: FrameSlice, surface: Color): Modifier = drawBehind {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return@drawBehind
    val radius = ALTERNATIVE_CORNER.toPx()
    val overflow = radius + ALTERNATIVE_BORDER.toPx()
    val blur = 3.dp.toPx()
    val reach = blur * 3
    clipRect(
        left = -reach,
        top = if (slice == FrameSlice.Top) -reach else 0f,
        right = size.width + reach,
        bottom = if (slice == FrameSlice.Bottom) size.height + reach else size.height,
    ) {
        drawIntoCanvas { canvas ->
            val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
                color = surface.toArgb()
                setShadowLayer(blur, 0f, 0.5.dp.toPx(), Color.Black.copy(alpha = 0.08f).toArgb())
            }
            canvas.nativeCanvas.drawRoundRect(
                0f,
                if (slice == FrameSlice.Top) 0f else -overflow,
                size.width,
                if (slice == FrameSlice.Bottom) size.height else size.height + overflow,
                radius,
                radius,
                paint,
            )
        }
    }
}

/**
 * A train's slice of its unified run card: a thin inset divider above every row after the first, rounded bottom
 * corners on the run's last train, and the list's usual 12dp gap below the last train.
 */
private fun Modifier.alternativeSegment(surface: Color, border: Color, divider: Color, first: Boolean, last: Boolean): Modifier = this
    .padding(bottom = if (last) 12.dp else 0.dp)
    .alternativeShadow(if (last) FrameSlice.Bottom else FrameSlice.Middle, surface)
    .clip(if (last) RoundedCornerShape(bottomStart = ALTERNATIVE_CORNER, bottomEnd = ALTERNATIVE_CORNER) else RectangleShape)
    .alternativeFrame(if (last) FrameSlice.Bottom else FrameSlice.Middle, border, divider = if (first) null else divider)

/**
 * Tops the container of a run of another station's trains with [AlternativeBanner], the top of the run's frame.
 */
@Composable
private fun AlternativeRunHeader(
    alternative: AlternativeStations,
    originId: String,
    destinationId: String,
    stations: StationsRepository,
    language: AppLanguage,
    surface: Color,
    accent: Color,
    modifier: Modifier = Modifier,
) {
    val topShape = RoundedCornerShape(topStart = ALTERNATIVE_CORNER, topEnd = ALTERNATIVE_CORNER)
    AlternativeBanner(
        alternative,
        originId,
        destinationId,
        stations,
        language,
        modifier
            .alternativeShadow(FrameSlice.Top, surface)
            .clip(topShape)
            .background(surface)
            .alternativeFrame(FrameSlice.Top, accent),
    )
}

/**
 * Which station another station's trains leave from or go to, and that the picked one has no trains at these hours, so
 * the rider never takes them for trains from the station they picked: a solid warning-orange banner over a run in the
 * list and atop such a train's details. Dark brown on the light theme's bright orange and white on the dark theme's
 * deep one both pass AA.
 */
@Composable
fun AlternativeBanner(
    alternative: AlternativeStations,
    originId: String,
    destinationId: String,
    stations: StationsRepository,
    language: AppLanguage,
    modifier: Modifier = Modifier,
    /** A warning sign before the texts, where the banner stands alone (route details), in the text's color: the ⚠️ emoji's yellow barely shows on the orange */
    showsWarningSign: Boolean = false,
) {
    val colors = BetterRailTheme.colors
    val unknown = stringResource(R.string.routeDetails_unknown)
    fun name(id: String) = stations[id]?.name(language) ?: unknown
    val (title, subtitle) = when (replacedStations(originId, destinationId, alternative)) {
        ReplacedStations.Origin ->
            stringResource(R.string.routes_alternativeTrainsFrom, name(alternative.originId)) to
                stringResource(R.string.routes_alternativeNoTrainsFrom, name(originId))
        ReplacedStations.Destination ->
            stringResource(R.string.routes_alternativeTrainsTo, name(alternative.destinationId)) to
                stringResource(R.string.routes_alternativeNoTrainsTo, name(destinationId))
        ReplacedStations.Both ->
            stringResource(R.string.routes_alternativeTrainsFromTo, name(alternative.originId), name(alternative.destinationId)) to
                stringResource(R.string.routes_alternativeNoTrainsBetween)
    }
    val onBanner = if (colors.isDark) Color.White else Color(0xFF4D3400)
    Row(
        modifier
            .fillMaxWidth()
            .background(colors.voucherBorder)
            // The text starts where the grouped rows' does: regular card padding plus the 2dp border
            .padding(horizontal = 18.dp, vertical = 12.dp)
            .semantics(mergeDescendants = true) { heading() },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        // At the largest font scales the texts need the room more
        if (showsWarningSign && LocalDensity.current.fontScale < 1.5f) TintedIcon(Icons.Filled.Warning, onBanner, 30.dp, Modifier.clearAndSetSemantics {})
        Column {
            Text(title, color = onBanner, style = BetterRailTheme.skin.label(18f, FontWeight.Bold).copy(lineHeight = 24.sp))
            Text(subtitle, color = onBanner, style = BetterRailTheme.skin.label(14f).copy(lineHeight = 19.sp))
        }
    }
}

@Composable
private fun NextDayButton(text: String, loading: Boolean, onClick: () -> Unit) {
    val colors = BetterRailTheme.colors
    Column(
        Modifier
            .fillMaxWidth()
            .height(48.dp)
            .alpha(if (loading) 0.5f else 1f)
            .clickable(enabled = !loading, onClick = onClick),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Text(text, style = BetterRailTheme.skin.heading(16f, FontWeight.Normal), color = colors.accentText, textAlign = TextAlign.Center)
        if (loading) {
            LoadingIndicator(Modifier.size(20.dp), color = colors.accentText)
        } else {
            TintedIcon(Icons.Filled.KeyboardArrowDown, colors.accentText, 24.dp)
        }
    }
}

@Composable
private fun Message(text: Int, onRetry: (() -> Unit)? = null) {
    val colors = BetterRailTheme.colors
    Column(
        Modifier.fillMaxWidth().padding(16.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(Icons.Filled.Search, contentDescription = null, tint = colors.text.copy(alpha = 0.7f), modifier = Modifier.padding(bottom = 8.dp).size(56.dp))
        Text(stringResource(text), color = colors.text, textAlign = TextAlign.Center, style = BetterRailTheme.skin.label(16f))
        if (onRetry != null) {
            TextButton(onClick = onRetry) { Text(stringResource(R.string.common_tryAgain), color = colors.accentText) }
        }
    }
}

@Composable
private fun FilteredMessage(ui: RouteListUi, viewModel: RouteListViewModel) {
    val colors = BetterRailTheme.colors
    val onlySlow = com.betterrail.data.routes.filterRouteData(ui.allData, false, ui.settings.maxChanges).isNotEmpty()
    val text = when {
        onlySlow -> R.string.routes_onlySlowTrainsFound
        ui.settings.maxChanges == 0 -> R.string.routes_noDirectTrainsFound
        else -> R.string.routes_noOneChangeTrainsFound
    }
    Column(
        Modifier.fillMaxSize().padding(horizontal = 24.dp).padding(bottom = 120.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Icon(Icons.Filled.Search, contentDescription = null, tint = colors.text.copy(alpha = 0.7f), modifier = Modifier.padding(bottom = 8.dp).size(56.dp))
        Text(stringResource(text), color = colors.text, textAlign = TextAlign.Center, modifier = Modifier.padding(bottom = 16.dp))
        Surface(
            onClick = { if (onlySlow) viewModel.setHideSlowTrains(false) else viewModel.setMaxChanges(null) },
            shape = RoundedCornerShape(30.dp),
            color = colors.primary,
        ) {
            Text(
                stringResource(if (onlySlow) R.string.routes_showSlowTrains else R.string.routes_showAllTrains),
                color = colors.whiteText,
                modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            )
        }
    }
}

@Composable
private fun DateWarningBanner(warning: com.betterrail.data.routes.RouteListWarning, language: AppLanguage) {
    val title = if (warning.type == ResultType.DifferentHour) {
        stringResource(R.string.modals_noTrainsFoundForHour)
    } else {
        stringResource(R.string.modals_noTrainsFoundForRequestedDate, DateFormatting.weekdayDate(warning.requestedTime.toLocalDate(), language))
    }
    val message = if (warning.type == ResultType.DifferentHour) {
        stringResource(R.string.modals_foundTrainsAtHour)
    } else {
        stringResource(R.string.modals_showingTrainsForDate, DateFormatting.weekdayDate(warning.routesDate.toLocalDate(), language))
    }
    WarningBanner(title, message, atBottom = true)
}

/** `atBottom`: nothing under it, so it also covers the bottom navigation bar. */
@Composable
private fun WarningBanner(title: String, message: String, atBottom: Boolean) {
    // Slides up once; the system animator scale (Remove animations) turns it off
    val shown = remember { MutableTransitionState(false).apply { targetState = true } }
    AnimatedVisibility(shown, enter = slideInVertically { it } + fadeIn()) {
        Column(
            Modifier
                .fillMaxWidth()
                .background(Color(0xFFFFF0C2))
                .border(0.5.dp, Color(0xFFD4A029))
                .windowInsetsPadding(if (atBottom) WindowInsets.navigationBars else WindowInsets.navigationBars.only(WindowInsetsSides.Horizontal))
                .padding(horizontal = 16.dp, vertical = 12.dp),
        ) {
            Text(title, color = Color(0xFF4D3400), style = BetterRailTheme.skin.label(14f, FontWeight.Bold))
            Text(message, color = Color(0xFF4D3400), style = BetterRailTheme.skin.label(14f))
        }
    }
}

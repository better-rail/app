package com.betterrail.ui.routelist

import android.content.Context
import android.content.Intent
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.IconButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import com.betterrail.ui.rememberHaptics
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.data.ride.isOnRideTrains
import com.betterrail.ui.ride.RideViewModel
import com.betterrail.R
import com.betterrail.data.routes.AlternativeStations
import com.betterrail.data.routes.ReplacedStations
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.RouteListItem
import com.betterrail.data.routes.ResultType
import com.betterrail.data.routes.endsAlternativeGroup
import com.betterrail.data.routes.initialScrollIndex
import com.betterrail.data.routes.isRouteInThePast
import com.betterrail.data.routes.replacedStations
import com.betterrail.data.routes.scrollAnchor
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.time.DateFormatting
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.components.HeaderGlyph
import com.betterrail.ui.components.RouteCard
import com.betterrail.ui.components.RouteHeader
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
    val flags by FeatureFlags.state.collectAsStateWithLifecycle()
    val snackbar = LocalSnackbarHostState.current
    val scope = rememberCoroutineScope()

    // Once, after the second search, behind the "show-train-info-prompt" flag; after the push transition settles
    val promptDue = flags.isOn(FlagKeys.SHOW_TRAIN_INFO_PROMPT) && ui.settings.trainSearchCount >= 2 && !ui.settings.seenTrainInfoPrompt && ui.status == LoadStatus.Loaded
    LaunchedEffect(promptDue) {
        if (!promptDue) return@LaunchedEffect
        delay(600)
        viewModel.markTrainInfoPromptSeen()
        showTrainInfoPrompt = true
    }
    // A website link to a trip opens its route details once the day loads
    LaunchedEffect(Unit) { viewModel.openTrip.collect(onOpenRoute) }

    Column(Modifier.fillMaxSize().background(colors.background)) {
        RouteHeader(
            origin = origin,
            destination = destination,
            language = language,
            onBack = onBack,
            editable = true,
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
                TintedIcon(
                    if (ui.isFavorite) R.drawable.ic_star_fill else R.drawable.ic_star,
                    if (ui.isFavorite) colors.yellow.copy(alpha = 0.75f) else HeaderGlyph,
                    27.dp,
                    height = 25.dp,
                    contentDescription = stringResource(R.string.favorites_title),
                )
            }
            Box {
                val filterCount = ui.settings.activeFilterCount
                IconButton(onClick = { menuOpen = true }) {
                    TintedIcon(
                        R.drawable.ic_ellipsis_regular,
                        if (filterCount > 0) Color(0xFFFBA928) else HeaderGlyph,
                        23.dp,
                        contentDescription = stringResource(R.string.routes_routeActions),
                    )
                }
                DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.fares_title)) },
                        onClick = {
                            menuOpen = false
                            haptics.perform(HapticFeedbackType.ContextClick)
                            showFares = true
                        },
                    )
                    DropdownMenuItem(
                        text = { Text(if (filterCount > 0) "${stringResource(R.string.routes_filter)} ($filterCount)" else stringResource(R.string.routes_filter)) },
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
                ui.data.isNotEmpty() -> RouteList(ui, viewModel, language, origin?.name(language), destination?.name(language), rideRoute, stations, onOpenRoute)
                ui.status == LoadStatus.Loading -> LoadingIndicator(Modifier.align(Alignment.TopCenter).padding(top = 32.dp).size(56.dp), color = colors.dim)
                ui.allData.isNotEmpty() -> FilteredMessage(ui, viewModel)
                ui.status == LoadStatus.NotFound -> Message(R.string.routes_noTrainsFound)
                ui.status == LoadStatus.NoInternet -> Message(R.string.routes_noInternetConnection, onRetry = viewModel::retry)
                ui.status == LoadStatus.RequestError -> Message(R.string.routes_routesError, onRetry = viewModel::retry)
            }
        }

        ui.warning?.let { warning -> WarningBanner(warning, language) }
    }

    if (showFares) FaresSheet(key.originId, key.destinationId) { showFares = false }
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
private fun RouteList(
    ui: RouteListUi,
    viewModel: RouteListViewModel,
    language: AppLanguage,
    originName: String?,
    destinationName: String?,
    rideRoute: RouteItem?,
    stations: StationsRepository,
    onOpenRoute: (RouteItem) -> Unit,
    vouchersViewModel: VouchersViewModel = hiltViewModel(),
) {
    val colors = BetterRailTheme.colors
    val vouchers by vouchersViewModel.all.collectAsStateWithLifecycle()
    val voucherLabel = voucherTitle(viewModel.key.originId.toIntOrNull() ?: 0)
    val context = LocalContext.current
    val density = LocalDensity.current
    val data = ui.data
    val today = IsraelTime.now().toLocalDate()
    // Opens on the train closest to the requested time
    val initialIndex = remember { initialScrollIndex(data, viewModel.requestedTime, viewModel.dateType) ?: 0 }
    val listState = rememberLazyListState(initialFirstVisibleItemIndex = initialIndex, initialFirstVisibleItemScrollOffset = with(density) { 16.dp.roundToPx() })
    val topRoute = rememberTopRouteIndex(data, listState)
    val hourEntries = if (ui.settings.showHourIndex) hourIndexEntries(data, topRoute) else emptyList()
    val showHourIndex = hourEntries.size >= 4 && density.fontScale <= HOUR_INDEX_MAX_FONT_SCALE
    val showHeader = ui.settings.showRouteCardHeader
    val now = rememberClock()
    val twelveHour = use12HourClock()
    val stickyOffset = with(density) { DATE_HEADER_HEIGHT.roundToPx() }
    val topPadding = with(density) { 16.dp.roundToPx() }
    // Another station's trains share a tinted, accent-framed container per run; opaque, so the theme's art doesn't show through
    val alternativeTint = colors.primary.copy(alpha = if (colors.isDark) 0.22f else 0.12f).compositeOver(colors.background)
    // The target row sits at the very top of the list, below a later day's pinned date header
    fun scrollOffsetFor(index: Int): Int {
        // A run's header is on its first train's day
        val item = data.getOrNull(index).let { if (it is RouteListItem.AlternativeHeader) data.getOrNull(index + 1) else it }
        val underSticky = item is RouteListItem.Route && item.route.trains[0].departureTime.toLocalDate() != today
        return topPadding - if (underSticky) stickyOffset else 0
    }
    SideEffect { viewModel.firstRowsShown() }
    // Once per list entry: coming back from route details keeps the position the rider left
    var positioned by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (!positioned) listState.scrollToItem(initialIndex, scrollOffsetFor(initialIndex))
        positioned = true
    }
    // The list stays put across filter changes, so re-anchor on the closest train
    var firstFilter by remember { mutableStateOf(true) }
    LaunchedEffect(ui.settings.hideSlowTrains, ui.settings.maxChanges) {
        if (firstFilter) { firstFilter = false; return@LaunchedEffect }
        initialScrollIndex(data, viewModel.requestedTime, viewModel.dateType)?.let { listState.animateScrollToItem(it, scrollOffsetFor(it)) }
    }

    Box(Modifier.fillMaxSize()) {
        LazyColumn(
            state = listState,
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(
                top = 16.dp,
                start = 12.dp,
                end = if (showHourIndex) 28.dp else 12.dp,
                bottom = 12.dp + navigationBarsBottom(),
            ),
        ) {
            data.forEachIndexed { index, item ->
                when (item) {
                    is RouteListItem.DateHeader -> {
                        val content: @Composable () -> Unit = { DateHeader(DateFormatting.dayHeader(item.date, language)) }
                        // Later days pin their date over the list; today's scrolls away
                        if (item.date == today) item(key = "date-${item.date}", contentType = "date") { content() }
                        else stickyHeader(key = "date-${item.date}", contentType = "date") { content() }
                    }
                    is RouteListItem.AlternativeHeader -> {
                        // A run always starts with its first train, which keys the header
                        val first = (data.getOrNull(index + 1) as? RouteListItem.Route)?.route?.id ?: index.toString()
                        item(key = "alternative-$first", contentType = "alternative") {
                            AlternativeRunHeader(item.stations, viewModel.key.originId, viewModel.key.destinationId, stations, language, alternativeTint, colors.primary, Modifier.animateItem())
                        }
                    }
                    is RouteListItem.Route -> item(key = item.route.id, contentType = "route") {
                        val route = item.route
                        val alternative = route.alternative
                        var menu by remember { mutableStateOf(false) }
                        val press = remember { PressPosition() }
                        val placement = if (alternative == null) Modifier.padding(bottom = 12.dp) else Modifier.alternativeSegment(alternativeTint, colors.primary, last = endsAlternativeGroup(data, index))
                        Box(Modifier.animateItem().then(placement).trackPress(press)) {
                            RouteCard(
                                route = route,
                                showHeader = showHeader,
                                hideSlowTrains = ui.settings.hideSlowTrains,
                                isPast = isRouteInThePast(route.trains.last().arrivalTime, route.trains.last().delay, now),
                                onClick = {
                                    viewModel.opening(route)
                                    onOpenRoute(route)
                                },
                                onLongClick = { menu = true },
                                isActiveRide = isOnRideTrains(rideRoute, route),
                                voucherLabel = voucherLabel.takeIf { vouchers?.let { findRouteVoucher(it, route) } != null },
                            )
                            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }, offset = press.menuOffset()) {
                                DropdownMenuItem(
                                    text = { Text(stringResource(R.string.routeDetails_addToCalendar)) },
                                    onClick = {
                                        menu = false
                                        ExternalActions.addRouteToCalendar(context, route, stations)
                                    },
                                )
                                DropdownMenuItem(
                                    text = { Text(stringResource(R.string.routes_share)) },
                                    onClick = {
                                        menu = false
                                        // Another station's train is shared with the stations it runs between
                                        val from = alternative?.let { stations[it.originId]?.name(language) } ?: originName
                                        val to = alternative?.let { stations[it.destinationId]?.name(language) } ?: destinationName
                                        shareRoute(context, route, from, to, language, twelveHour)
                                    },
                                )
                            }
                        }
                    }
                }
            }
            item(key = "footer") {
                val next = ui.nextDay
                if (next != null) NextDayButton(DateFormatting.dayHeader(next.toLocalDate(), language), ui.loadingNextDay, viewModel::loadNextDay)
            }
        }
        if (showHourIndex) {
            val topHour = remember(data, topRoute) {
                derivedStateOf { (data.getOrNull(topRoute.value) as? RouteListItem.Route)?.route?.trains?.get(0)?.departureTime?.hour ?: -1 }
            }
            // Keeps the date header (and a run's header) in view when jumping to the first train of a day (or of a run)
            fun jumpTarget(entry: HourIndexEntry) = scrollAnchor(data, entry.index)
            HourIndexBar(
                entries = hourEntries,
                topHour = topHour,
                onSelect = { entry ->
                    val target = jumpTarget(entry)
                    listState.requestScrollToItem(target, scrollOffsetFor(target))
                },
                // Centred in the list above the navigation bar, as RN
                modifier = Modifier.fillMaxSize().padding(bottom = navigationBarsBottom()),
            )
        }
    }
}

/** Israel time, ticking every 30 s while the screen is started, so departed trains grey out on their own. */
@Composable
private fun rememberClock(): java.time.LocalDateTime {
    val lifecycle = androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    val now by androidx.compose.runtime.produceState(IsraelTime.now(), lifecycle) {
        lifecycle.repeatOnLifecycle(androidx.lifecycle.Lifecycle.State.STARTED) {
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
private fun DateHeader(text: String) {
    val colors = BetterRailTheme.colors
    Row(
        Modifier.fillMaxWidth().height(DATE_HEADER_HEIGHT).background(colors.background),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(text, style = BetterRailTheme.skin.heading(16f, FontWeight.Normal), color = colors.accentText)
    }
}

/** Which slice of a run's frame a row draws: the header and each train are separate list items. */
private enum class FrameSlice { Top, Middle, Bottom }

/**
 * Draws one row's slice of a run's tinted, bordered container. Each slice draws the whole rounded frame stretched past
 * the edges other rows own and clips it to itself, so the rows join seamlessly into one framed card.
 */
private fun Modifier.alternativeFrame(slice: FrameSlice, tint: Color, border: Color): Modifier = drawBehind {
    val stroke = ALTERNATIVE_BORDER.toPx()
    val radius = ALTERNATIVE_CORNER.toPx()
    val overflow = radius + stroke
    val frameTop = if (slice == FrameSlice.Top) 0f else -overflow
    val frameBottom = if (slice == FrameSlice.Bottom) size.height else size.height + overflow
    clipRect {
        drawRoundRect(tint, Offset(0f, frameTop), Size(size.width, frameBottom - frameTop), CornerRadius(radius))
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
 * A train's slice of its run's container: the header draws the top, and the run's last train the rounded bottom.
 * The side inset stays small (border included) so the times line up with the regular cards'.
 */
private fun Modifier.alternativeSegment(tint: Color, border: Color, last: Boolean): Modifier = this
    .padding(bottom = if (last) 12.dp else 0.dp)
    .alternativeFrame(if (last) FrameSlice.Bottom else FrameSlice.Middle, tint, border)
    .padding(start = 6.dp, end = 6.dp, bottom = 8.dp)

/**
 * Tops the container of a run of another station's trains: which station they leave from or go to, and that the
 * picked one has no trains at these hours, so the rider never takes them for trains from the station they picked.
 */
@Composable
private fun AlternativeRunHeader(
    alternative: AlternativeStations,
    originId: String,
    destinationId: String,
    stations: StationsRepository,
    language: AppLanguage,
    tint: Color,
    accent: Color,
    modifier: Modifier = Modifier,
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
    // A solid accent banner, white text as on primary buttons: the card's most prominent part, so riders notice it
    Column(
        modifier
            .fillMaxWidth()
            .alternativeFrame(FrameSlice.Top, tint, accent)
            .semantics(mergeDescendants = true) { heading() }
            .padding(bottom = 8.dp),
    ) {
        Column(
            Modifier
                .fillMaxWidth()
                .background(accent, RoundedCornerShape(topStart = ALTERNATIVE_CORNER, topEnd = ALTERNATIVE_CORNER))
                .padding(horizontal = 16.dp, vertical = 12.dp),
        ) {
            Text(title, color = colors.whiteText, style = BetterRailTheme.skin.label(18f, FontWeight.Bold).copy(lineHeight = 24.sp))
            Text(subtitle, color = colors.whiteText.copy(alpha = 0.88f), style = BetterRailTheme.skin.label(14f).copy(lineHeight = 19.sp))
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
            TintedIcon(R.drawable.ic_chevron, colors.accentText, 7.dp, Modifier.rotate(-90f), height = 15.dp)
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
        TintedIcon(R.drawable.ic_search, colors.text.copy(alpha = 0.7f), 57.5.dp, Modifier.padding(bottom = 8.dp))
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
        TintedIcon(R.drawable.ic_search, colors.text.copy(alpha = 0.7f), 57.5.dp, Modifier.padding(bottom = 8.dp))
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
private fun WarningBanner(warning: com.betterrail.data.routes.RouteListWarning, language: AppLanguage) {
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
    val snackbar = LocalSnackbarHostState.current
    var presented by rememberSaveable(warning) { mutableStateOf(false) }
    LaunchedEffect(warning) {
        if (presented) return@LaunchedEffect
        presented = true
        snackbar.showSnackbar("$title\n$message", withDismissAction = true)
    }
    Column(
        Modifier
            .fillMaxWidth()
            .background(Color(0xFFFFF0C2))
            .border(0.5.dp, Color(0xFFD4A029))
            .navigationBarsPadding()
            .padding(horizontal = 16.dp, vertical = 12.dp),
    ) {
        Text(title, color = Color(0xFF4D3400), style = BetterRailTheme.skin.label(14f, FontWeight.Bold))
        Text(message, color = Color(0xFF4D3400), style = BetterRailTheme.skin.label(14f))
    }
}

/** The share sheet text the RN app builds in `route-share-helpers.ts`. */
fun shareRoute(context: Context, route: RouteItem, originName: String?, destinationName: String?, language: AppLanguage, twelveHour: Boolean) {
    val arrow = if (language.isRtl) "←" else "→"
    val unknown = context.getString(R.string.routeDetails_unknown)
    val text = listOf(
        "🚆 ${originName ?: unknown} $arrow ${destinationName ?: unknown}",
        "",
        "📅 ${route.departureTime.format(java.time.format.DateTimeFormatter.ofPattern("dd/MM/yyyy"))}",
        "${context.getString(R.string.routes_departsAt)} ${DateFormatting.time(route.departureTime, twelveHour)}",
        "${context.getString(R.string.routes_arrivesAt)} ${DateFormatting.time(route.arrivalTime, twelveHour)}",
    ).joinToString("\n")
    val intent = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
    context.startActivity(Intent.createChooser(intent, context.getString(R.string.routes_routeDetails)))
}


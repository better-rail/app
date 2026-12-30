package com.betterrail.ui.buses

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Star
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import com.betterrail.R
import com.betterrail.data.buses.BoardRow
import com.betterrail.data.buses.BusBadge
import com.betterrail.data.buses.BusDeparture
import com.betterrail.data.buses.BusLine
import com.betterrail.data.buses.BusLines
import com.betterrail.data.buses.BusSummary
import com.betterrail.data.buses.BusesRepository
import com.betterrail.data.buses.StationBuses
import com.betterrail.data.buses.TransitApp
import com.betterrail.data.cache.QueryState
import com.betterrail.data.prefs.FavoriteBusLine
import com.betterrail.data.prefs.UserDataRepository
import com.betterrail.data.ride.epochMs
import com.betterrail.data.ride.epochToIsrael
import com.betterrail.data.routes.Train
import com.betterrail.data.routes.displayedStationDelay
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.time.DateFormatting
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.Heebo
import com.betterrail.ui.use12HourClock
import dagger.assisted.Assisted
import dagger.assisted.AssistedFactory
import dagger.assisted.AssistedInject
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

data class BusesUi(
    /** The station's buses; null before an answer, after a failure, and for a train too far off to ask about */
    val buses: StationBuses? = null,
    /** The lines the rider starred at this station, in the order starred */
    val favorites: List<FavoriteBusLine> = emptyList(),
    val loading: Boolean = false,
    /** The last fetch failed and there's nothing to show */
    val failed: Boolean = false,
    /** The app the rider opens lines in; null until they choose one */
    val transitApp: TransitApp? = null,
)

/** A train station's bus departures and the lines the rider starred there, for route details' section and its board. */
@OptIn(ExperimentalCoroutinesApi::class)
@HiltViewModel(assistedFactory = BusesViewModel.Factory::class)
class BusesViewModel @AssistedInject constructor(
    @Assisted private val stationId: Int,
    @Assisted private val locale: String,
    private val repository: BusesRepository,
    private val userData: UserDataRepository,
) : ViewModel() {
    @AssistedFactory
    interface Factory {
        fun create(stationId: Int, locale: String): BusesViewModel
    }

    /** The train's arrival (epoch ms) the buses are asked from; null asks for none */
    private val askTime = MutableStateFlow<Long?>(null)

    // The last answer, shown while another window loads (the train's delay moved its arrival) rather than blinking away
    private var last: StationBuses? = null

    private val query: Flow<QueryState<StationBuses>?> = askTime.flatMapLatest { time ->
        if (time == null) flowOf<QueryState<StationBuses>?>(null) else repository.departures(stationId, time, locale)
    }

    val ui: StateFlow<BusesUi> = combine(query, repository.favorites(stationId), userData.settings) { state, favorites, settings ->
        val app = TransitApp.fromId(settings.transitApp)
        if (state == null) {
            last = null
            BusesUi(favorites = favorites, transitApp = app)
        } else {
            val fresh = state.data
            if (fresh != null) last = fresh
            val buses = fresh ?: if (state.error == null) last else null
            val failed = buses == null && state.error != null && !state.isFetching
            BusesUi(buses, favorites, loading = buses == null && !failed, failed = failed, transitApp = app)
        }
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), BusesUi())

    fun show(time: Long?) {
        askTime.value = time
    }

    fun retry() = repository.retry()

    /** Stars the row's line at its stop, which route details then shows, or unstars it */
    fun toggle(row: BoardRow, buses: StationBuses) {
        viewModelScope.launch {
            val starred = repository.toggle(row, buses)
            // The station isn't sent (Analytics: never station ids)
            Analytics.track(if (starred) "bus_line_starred" else "bus_line_unstarred")
        }
    }

    /** The app lines open in from now on; a long press on "Open in app" picks another */
    fun choose(app: TransitApp) {
        viewModelScope.launch { userData.updateSettings { it.copy(transitApp = app.id) } }
    }
}

/**
 * The buses leaving the station the rider gets off at, as an inset group under its own title (iOS `RouteBusesRow`).
 * The title opens the departure board; the group holds the next departure of each line the rider starred there, and
 * a line opens in place, as on the board. Before any are starred, it asks the rider to choose. When no bus leaves then, or the
 * times aren't out yet, it says so instead, and opens nothing.
 *
 * [now] is the screen's clock (epoch ms), which moves every minute. [namesStation] puts the station's name in the title, for
 * when it isn't the one right above.
 */
@Composable
fun DestinationBuses(train: Train, stationName: String, now: Long, namesStation: Boolean = false) {
    val stationId = train.destinationStationId
    val language = currentLanguage()
    val twelveHour = use12HourClock()
    val haptics = rememberHaptics()
    val viewModel = hiltViewModel<BusesViewModel, BusesViewModel.Factory>(
        key = "buses-$stationId-${language.code}",
        creationCallback = { it.create(stationId, language.code) },
    )
    // The buses the rider can catch: from when the train gets there, with its delay
    val arrival = train.arrivalTime.plusMinutes(displayedStationDelay(train, stationId).toLong()).epochMs()
    val askTime = BusLines.askTime(arrival, now)
    LaunchedEffect(viewModel, askTime) { viewModel.show(askTime) }
    val ui by viewModel.ui.collectAsStateWithLifecycle()
    var showSheet by rememberSaveable { mutableStateOf(false) }
    val time = { ms: Long -> DateFormatting.time(epochToIsrael(ms), twelveHour) }

    RouteBusesRow(
        title = if (namesStation) stringResource(R.string.buses_titleFrom, stationName) else stringResource(R.string.buses_title),
        summary = BusLines.summary(ui.buses, arrival, now, ui.favorites, failed = ui.failed),
        time = time,
        preferred = ui.transitApp,
        actions = rememberBusActions(language, viewModel::choose),
        onExpand = {
            haptics.perform(HapticFeedbackType.ContextClick)
            Analytics.track("bus_row_expanded")
        },
    ) {
        haptics.perform(HapticFeedbackType.ContextClick)
        Analytics.track("buses_sheet_opened")
        showSheet = true
    }
    if (showSheet) {
        BusesSheet(
            ui = ui,
            stationName = stationName,
            time = time,
            language = language,
            onExpand = {
                haptics.perform(HapticFeedbackType.ContextClick)
                Analytics.track("bus_row_expanded")
            },
            onFavorite = { row, buses ->
                haptics.perform(HapticFeedbackType.ContextClick)
                viewModel.toggle(row, buses)
            },
            onChooseApp = viewModel::choose,
            onRetry = {
                haptics.perform(HapticFeedbackType.ContextClick)
                viewModel.retry()
            },
            onDismiss = { showSheet = false },
        )
    }
}

@Composable
private fun RouteBusesRow(
    title: String,
    summary: BusSummary,
    time: (Long) -> String,
    preferred: TransitApp?,
    actions: BusActions,
    onExpand: () -> Unit,
    onOpenBoard: () -> Unit,
) {
    if (summary == BusSummary.Hidden) return
    // A starred line opens in place, with what the board's row would show; its [BoardRow.id]
    var expandedLine by rememberSaveable { mutableStateOf<String?>(null) }
    // Every state keeps the header and the group, so an answer fills them in place rather than pushing the screen down
    Column(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 16.dp)) {
        when (summary) {
            BusSummary.Hidden -> Unit
            is BusSummary.Loading -> {
                BusesHeader(title, if (summary.favorites > 0) onOpenBoard else null)
                val loading = stringResource(R.string.buses_row_loading)
                BusGroup {
                    // Before any line is starred the answer is the same row, which opens the board whatever it holds
                    if (summary.favorites == 0) {
                        Choose(onOpenBoard)
                    } else {
                        Column(Modifier.clearAndSetSemantics { contentDescription = loading }) {
                            repeat(summary.favorites) { index ->
                                if (index > 0) BusSeparator()
                                SkeletonRow()
                            }
                        }
                    }
                }
            }
            BusSummary.Later, BusSummary.None, BusSummary.Unavailable -> {
                // Too far ahead for bus times, the board would hold nothing yet
                BusesHeader(title, if (summary == BusSummary.Later) null else onOpenBoard)
                val text = when (summary) {
                    BusSummary.Later -> R.string.buses_row_later
                    BusSummary.None -> R.string.buses_row_none
                    else -> R.string.buses_unavailable
                }
                BusGroup { Caption(stringResource(text)) }
            }
            is BusSummary.Departures -> {
                BusesHeader(title, if (summary.favorites > 0) onOpenBoard else null)
                val several = BusLines.linesAtSeveralStops(summary.next, summary.quiet)
                BusGroup {
                    if (summary.favorites == 0) Choose(onOpenBoard)
                    summary.next.forEachIndexed { index, row ->
                        // By the row, so an opened one stays itself when new times reorder them
                        key(row.id) {
                            if (index > 0) BusSeparator()
                            val isExpanded = expandedLine == row.id
                            val stopName = if (row.line.id in several) row.stop?.name else null
                            val spoken = spokenRow(row, time, stopName)
                            val expandHint = stringResource(R.string.buses_expandHint)
                            val state = stringResource(if (isExpanded) R.string.buses_expanded else R.string.buses_collapsed)
                            BusRow(
                                row,
                                time,
                                Modifier
                                    .clickable(onClickLabel = if (isExpanded) null else expandHint, role = Role.Button) {
                                        expandedLine = if (isExpanded) null else row.id
                                        if (!isExpanded) onExpand()
                                    }
                                    .clearAndSetSemantics {
                                        contentDescription = spoken
                                        stateDescription = state
                                    }
                                    .padding(horizontal = 12.dp),
                                expanded = isExpanded,
                                stopName = stopName,
                            )
                            AnimatedVisibility(isExpanded, enter = fadeIn() + expandVertically(), exit = fadeOut() + shrinkVertically()) {
                                BusRowDetails(row, preferred, time, actions)
                            }
                        }
                    }
                    summary.quiet.forEachIndexed { index, line ->
                        key(line.rowId) {
                            if (index > 0 || summary.next.isNotEmpty()) BusSeparator()
                            QuietRow(line, if (line.id in several) line.stopName else null)
                        }
                    }
                }
            }
        }
    }
}

/** The title, and a link to the whole board whenever it has bus times to show, whatever the group holds */
@Composable
private fun BusesHeader(title: String, onOpenBoard: (() -> Unit)?) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    Row(
        Modifier.fillMaxWidth().heightIn(min = 36.dp).padding(start = 4.dp, bottom = 8.dp),
        verticalAlignment = Alignment.Bottom,
    ) {
        Text(
            title,
            style = skin.subheading(17f),
            color = colors.text,
            modifier = Modifier.weight(1f).alignByBaseline().semantics { heading() },
        )
        // Its own button, so the press shows on the link alone
        if (onOpenBoard != null) Text(
            stringResource(R.string.buses_row_all),
            style = skin.label(15f),
            color = colors.accentText,
            modifier = Modifier
                .alignByBaseline()
                .clip(RoundedCornerShape(8.dp))
                .clickable(onClickLabel = stringResource(R.string.buses_row_hint), role = Role.Button, onClick = onOpenBoard)
                .padding(horizontal = 6.dp, vertical = 2.dp),
        )
    }
}

/**
 * A starred line that doesn't leave in the hour, while others do: its row as a departure's, dimmed, with a dash where
 * the time goes. TalkBack says why. [stopName] as on [BusRow].
 */
@Composable
private fun QuietRow(line: FavoriteBusLine, stopName: String?) {
    val colors = BetterRailTheme.colors
    val quiet = stringResource(R.string.buses_row_quiet)
    val spoken = listOfNotNull(stringResource(R.string.buses_line, line.line), line.destination.ifEmpty { null }, stopName).joinToString(", ") + ". " + quiet
    Row(
        Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = spoken }.padding(horizontal = 12.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(rowGap),
    ) {
        Box(Modifier.heightIn(min = rowLine).alpha(0.45f), contentAlignment = Alignment.Center) {
            LineBadge(line.line, line.color, size = ROW_BADGE)
        }
        Column(Modifier.weight(1f)) {
            Text(
                line.destination,
                style = BetterRailTheme.skin.label(16.5f),
                color = colors.label,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (stopName != null) RowStop(stopName)
        }
        Text("—", style = busClockStyle(), color = colors.label, maxLines = 1)
    }
}

/** A departure's row while the times load: the same frame as [BusRow], with bars where its words go */
@Composable
private fun SkeletonRow() {
    val skin = BetterRailTheme.skin
    val pulse by rememberInfiniteTransition(label = "skeleton").animateFloat(
        initialValue = 0.5f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(800), RepeatMode.Reverse),
        label = "pulse",
    )
    val fill = BetterRailTheme.colors.placeholder.copy(alpha = 0.3f)
    val bar = Modifier.graphicsLayer { alpha = pulse }.background(fill, RoundedCornerShape(6.dp))
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(rowGap),
    ) {
        Box(bar.size(width = (ROW_BADGE * 2.85f).dp, height = (ROW_BADGE * 1.6f).dp))
        Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
            // An unseen line of the title's text holds the row at its height
            Text(" ", style = skin.label(16.5f))
            Box(bar.fillMaxWidth(0.6f).height(14.dp))
        }
        Box(contentAlignment = Alignment.Center) {
            ClockSpace()
            Box(bar.matchParentSize().padding(vertical = 4.dp))
        }
    }
}

/** An unseen departure time, so a row without one is as tall and as indented as one with it */
@Composable
private fun ClockSpace(modifier: Modifier = Modifier) {
    Text("00:00", style = busClockStyle(), maxLines = 1, softWrap = false, modifier = modifier.alpha(0f))
}

/** A settings-style inset group */
@Composable
internal fun BusGroup(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Column(modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(BetterRailTheme.colors.secondaryBackground)) { content() }
}

@Composable
private fun Caption(text: String) {
    Text(
        text,
        style = BetterRailTheme.skin.label(14.5f),
        color = BetterRailTheme.colors.label,
        // As tall as a one-line row, so a caption in place of the "Choose your lines" row moves nothing
        modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp).wrapContentHeight(Alignment.CenterVertically).padding(12.dp),
    )
}

/** Before any line is starred: opens the board, where they are starred */
@Composable
private fun Choose(onOpen: () -> Unit) {
    val colors = BetterRailTheme.colors
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(onClickLabel = stringResource(R.string.buses_row_hint), role = Role.Button, onClick = onOpen)
            .padding(12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        ChooseBadge()
        Text(
            stringResource(R.string.buses_row_choose),
            style = BetterRailTheme.skin.label(16f, FontWeight.SemiBold),
            color = colors.text,
            modifier = Modifier.weight(1f),
        )
    }
}

@Composable
private fun ChooseBadge() {
    val colors = BetterRailTheme.colors
    Box(Modifier.size(45.dp)) {
        Box(
            Modifier
                .size(42.dp)
                .align(Alignment.TopStart)
                .background(colors.accentText.copy(alpha = 0.12f), RoundedCornerShape(12.dp)),
            contentAlignment = Alignment.Center,
        ) {
            TintedIcon(R.drawable.ic_bus, colors.accentText, 22.dp)
        }
        Box(
            Modifier
                .size(18.dp)
                .align(Alignment.BottomEnd)
                .shadow(1.5.dp, CircleShape, ambientColor = Color.Black.copy(alpha = 0.2f), spotColor = Color.Black.copy(alpha = 0.2f))
                .background(colors.secondaryBackground, CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            TintedIcon(Icons.Filled.Star, colors.yellow, 11.dp)
        }
    }
}

/** The line between two rows of a group, from where a row's content starts */
@Composable
internal fun BusSeparator(start: Dp = 12.dp) {
    HorizontalDivider(Modifier.padding(start = start), thickness = Dp.Hairline, color = BetterRailTheme.colors.separator)
}

/** The badge's width at the rows' size */
private const val ROW_BADGE = 15f
private val rowGap = 12.dp

/** Where a row's text starts, for what lines up under it */
internal val busRowTextInset: Dp get() = (ROW_BADGE * 2.85f).dp + rowGap

/**
 * A departure as a row of a settings-style group (iOS `BusRow`): the line's badge, where it goes, then its clock time,
 * the one bold thing. A bus the rider can't walk to in time says so in red. [stopName] is the stop it leaves from, under
 * where it goes: for a line listed at several without their headers.
 */
@Composable
internal fun BusRow(row: BoardRow, time: (Long) -> String, modifier: Modifier = Modifier, expanded: Boolean = false, stopName: String? = null) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    // Opened, the destination shows whole, wrapping under itself; the badge and the time stay by its first line
    Row(
        modifier.fillMaxWidth().animateContentSize().padding(vertical = 12.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(rowGap),
    ) {
        Box(Modifier.heightIn(min = rowLine).alpha(if (row.isCatchable) 1f else 0.45f), contentAlignment = Alignment.Center) {
            LineBadge(row.line.line, row.line.color, size = ROW_BADGE)
        }
        // A departure the walk is longer than the wait for shows only dimmed; TalkBack says it (`spokenRow`)
        Column(Modifier.weight(1f)) {
            Text(
                busRowTitle(row.line),
                style = skin.label(16.5f),
                color = colors.text,
                maxLines = if (expanded) Int.MAX_VALUE else 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.heightIn(min = rowLine).wrapContentHeight(Alignment.CenterVertically),
            )
            if (stopName != null) RowStop(stopName)
        }
        Box(Modifier.heightIn(min = rowLine), contentAlignment = Alignment.Center) {
            BusClock(row.departure, time, dim = !row.isCatchable)
        }
    }
}

/** The stop a row's line leaves from, under where it goes */
@Composable
private fun RowStop(name: String) {
    Text(name, style = BetterRailTheme.skin.label(14f), color = BetterRailTheme.colors.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
}

/** A row's first line: as tall as its badge */
private val rowLine = (ROW_BADGE * 1.6f).dp

/** A departure's time in the route's time face, [size] its sp without a theme face, marked when it follows the bus's position */
@Composable
internal fun BusClock(departure: BusDeparture, time: (Long) -> String, dim: Boolean, size: Float = 18f) {
    val colors = BetterRailTheme.colors
    val style = busClockStyle(size)
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
        if (departure.live) TintedIcon(R.drawable.ic_live, colors.success, (size * 0.55f).dp, contentDescription = stringResource(R.string.buses_live))
        Text(time(departure.time), style = style, color = if (dim) colors.label else colors.text, maxLines = 1, softWrap = false)
    }
}

/** The route's time face at [size] sp of the app's own face */
@Composable
internal fun busClockStyle(size: Float = 18f): TextStyle {
    val timeFont = BetterRailTheme.skin.timeFont
    return if (timeFont != null) {
        TextStyle(fontFamily = timeFont.family, fontSize = (timeFont.size * 0.75f * size / 18f).sp, letterSpacing = timeFont.letterSpacing.sp)
    } else {
        TextStyle(fontFamily = Heebo, fontWeight = FontWeight.Bold, fontSize = size.sp, fontFeatureSettings = "tnum")
    }
}

/** Where it goes; a line the rail API names no destination for is known by its operator */
@Composable
internal fun busRowTitle(line: BusLine): String = line.destination.ifEmpty { line.operator ?: stringResource(R.string.buses_line, ltr(line.line)) }

/** "Line 60א, Kidma. 20:40. Live." With [stopName] after where it goes, when the row shows it. */
@Composable
internal fun spokenRow(row: BoardRow, time: (Long) -> String, stopName: String? = null): String = listOfNotNull(
    listOfNotNull(stringResource(R.string.buses_line, row.line.line), row.line.destination.ifEmpty { null }).joinToString(", "),
    stopName,
    time(row.departure.time),
    if (row.departure.live) stringResource(R.string.buses_live) else null,
    if (row.isCatchable) null else stringResource(R.string.buses_hardToCatch),
).joinToString(". ")

/** A line's fill from the server's "#RRGGBB", and the text that reads on it */
internal data class BusColors(val background: Color, val text: Color)

@Composable
internal fun busColors(hex: String?): BusColors {
    val rgb = BusBadge.rgb(hex)
    if (rgb == null) return BusColors(if (BetterRailTheme.colors.isDark) Color(0xFF8E8E93) else Color(0xFF555555), Color.White)
    val fill = BusBadge.fill(rgb)
    return BusColors(Color(0xFF000000L or fill.rgb.toLong()), if (fill.darkText) Color.Black else Color.White)
}

/** Kept left to right inside any text, so right-to-left text doesn't reorder a line number ("60א") or a time */
internal fun ltr(text: String) = "\u2066$text\u2069"

/**
 * A bus line's number on its operator's brand colour ([color], "#RRGGBB"), as on the bus's own sign. A line whose
 * operator has no colour gets the timeline glyphs' grey. Every badge of a [size]
 * (the digits' sp) is as wide as the others, so what follows one starts at the same place on every row; a long number
 * ("142א") is set smaller inside it.
 */
@Composable
internal fun LineBadge(line: String, color: String?, size: Float = 16f) {
    val (fill, text) = busColors(color)
    val shape = RoundedCornerShape((size * 0.4f).dp)
    // Room for three characters at full size
    val digits = when {
        line.length <= 3 -> size
        line.length == 4 -> size * 0.8f
        else -> size * 0.66f
    }
    Box(
        Modifier
            .size(width = (size * 2.85f).dp, height = (size * 1.6f).dp)
            .background(fill, shape)
            // A hairline keeps a dark brand colour apart from a dark ground, and a pale one from a light ground
            .border(0.5.dp, BetterRailTheme.colors.text.copy(alpha = 0.1f), shape),
        contentAlignment = Alignment.Center,
    ) {
        Text(line, style = TextStyle(fontFamily = Heebo, fontWeight = FontWeight.Bold, fontSize = digits.sp), color = text, maxLines = 1, softWrap = false)
    }
}

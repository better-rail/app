package com.betterrail.ui.buses

import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import com.betterrail.R
import com.betterrail.data.buses.BusBadge
import com.betterrail.data.buses.BusChip
import com.betterrail.data.buses.BusLine
import com.betterrail.data.buses.BusLines
import com.betterrail.data.buses.BusSummary
import com.betterrail.data.buses.BusesRepository
import com.betterrail.data.buses.StationBuses
import com.betterrail.data.buses.TransitApp
import com.betterrail.data.cache.QueryState
import com.betterrail.data.prefs.RecentBusLine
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
    /** The lines the rider opened lately at this station, most recent first */
    val recents: List<RecentBusLine> = emptyList(),
    val loading: Boolean = false,
    /** The last fetch failed and there's nothing to show */
    val failed: Boolean = false,
    /** The app the rider opens lines in; null until they choose one */
    val transitApp: TransitApp? = null,
)

/** A train station's bus departures and the rider's recent lines there, for route details' section and its board. */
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

    val ui: StateFlow<BusesUi> = combine(query, repository.recents(stationId), userData.settings) { state, recents, settings ->
        val app = TransitApp.fromId(settings.transitApp)
        if (state == null) {
            last = null
            BusesUi(recents = recents, transitApp = app)
        } else {
            val fresh = state.data
            if (fresh != null) last = fresh
            val buses = fresh ?: if (state.error == null) last else null
            val failed = buses == null && state.error != null && !state.isFetching
            BusesUi(buses, recents, loading = buses == null && !failed, failed = failed, transitApp = app)
        }
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), BusesUi())

    fun show(time: Long?) {
        askTime.value = time
    }

    fun retry() = repository.retry()

    /** An opened row's line is one the rider looks at here: route details puts it first next time */
    fun remember(line: BusLine) {
        viewModelScope.launch { repository.remember(stationId, line) }
        Analytics.track("bus_row_expanded")
    }

    /** The app lines open in from now on; Settings can change it, or go back to asking */
    fun choose(app: TransitApp) {
        viewModelScope.launch { userData.updateSettings { it.copy(transitApp = app.id) } }
    }
}

/**
 * The buses leaving the station the rider gets off at, as a section of its own under it (iOS `RouteBusesRow`). Its
 * title opens the departure board; under it, a tile per line in the line's colour says how many minutes after the
 * arrival it leaves, the rider's recent lines first. When no bus leaves then, or the times aren't out yet, it says so
 * instead, and opens nothing.
 *
 * [now] is the screen's clock (epoch ms), which moves every minute.
 */
@Composable
fun DestinationBuses(train: Train, stationName: String, now: Long) {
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

    RouteBusesRow(BusLines.summary(ui.buses, arrival, now, ui.recents), isBeforeArrival = arrival > now) {
        haptics.perform(HapticFeedbackType.ContextClick)
        Analytics.track("buses_sheet_opened")
        showSheet = true
    }
    if (showSheet) {
        BusesSheet(
            ui = ui,
            stationName = stationName,
            arrival = arrival,
            now = now,
            time = { ms -> DateFormatting.time(epochToIsrael(ms), twelveHour) },
            language = language,
            onExpand = {
                haptics.perform(HapticFeedbackType.ContextClick)
                viewModel.remember(it)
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

/** A band of its own under the destination station, set apart by a gap as the stations' bands are from the change block */
@Composable
private fun RouteBusesRow(summary: BusSummary, isBeforeArrival: Boolean, onOpen: () -> Unit) {
    if (summary == BusSummary.Hidden) return
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    Column(Modifier.fillMaxWidth().padding(top = 12.dp).background(colors.secondaryBackground).padding(vertical = 16.dp)) {
        when (summary) {
            BusSummary.Hidden -> Unit
            BusSummary.Later, BusSummary.None -> Column(
                Modifier.padding(horizontal = 20.dp).semantics(mergeDescendants = true) {},
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                BusesHeader(isButton = false)
                Text(
                    stringResource(if (summary == BusSummary.Later) R.string.buses_row_later else R.string.buses_row_none),
                    style = skin.label(14.5f),
                    color = colors.label,
                )
            }
            is BusSummary.Departures -> {
                val title = stringResource(R.string.buses_title)
                val hint = stringResource(R.string.buses_row_hint)
                val subtitle = pluralStringResource(R.plurals.buses_row_lines, summary.lines, summary.lines.toString()) + " · " +
                    stringResource(if (isBeforeArrival) R.string.buses_row_afterArrival else R.string.buses_row_fromNow)
                Column(
                    Modifier
                        .fillMaxWidth()
                        .clickable(onClickLabel = hint, role = Role.Button, onClick = onOpen)
                        .clearAndSetSemantics { contentDescription = "$title, $subtitle" }
                        .padding(horizontal = 20.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    BusesHeader(isButton = true)
                    Text(subtitle, style = skin.label(14.5f), color = colors.label)
                }
                // Each line's next departure, on its own colour; any of them opens the board
                Row(
                    Modifier.fillMaxWidth().padding(top = 12.dp).horizontalScroll(rememberScrollState()).padding(horizontal = 20.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    summary.next.forEach { BusTile(it, isBeforeArrival, onOpen) }
                }
            }
        }
    }
}

@Composable
private fun BusesHeader(isButton: Boolean) {
    val colors = BetterRailTheme.colors
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        TintedIcon(R.drawable.ic_bus, colors.text.copy(alpha = if (isButton) 1f else 0.5f), 18.dp)
        Text(
            stringResource(R.string.buses_title),
            style = BetterRailTheme.skin.subheading(18f),
            color = colors.text.copy(alpha = if (isButton) 1f else 0.7f),
            modifier = Modifier.weight(1f),
        )
        if (isButton) TintedIcon(Icons.AutoMirrored.Filled.KeyboardArrowRight, colors.label, 20.dp)
    }
}

/**
 * A line's next departure on the line's colour, as on the bus's sign: the number, then the minutes, large, with the
 * live signal when it follows the bus.
 */
@Composable
private fun BusTile(chip: BusChip, isBeforeArrival: Boolean, onOpen: () -> Unit) {
    val fill = busColors(chip.color)
    val spoken = listOfNotNull(
        stringResource(R.string.buses_line, chip.line),
        spokenWhen(chip.minutes, isBeforeArrival),
        if (chip.live) stringResource(R.string.buses_live) else null,
    ).joinToString(", ")
    val shape = RoundedCornerShape(18.dp)
    // As wide as its widest line, so the live signal sits at the tile's end
    Column(
        Modifier
            .width(IntrinsicSize.Max)
            .widthIn(min = 82.dp)
            .clip(shape)
            .background(fill.background)
            .border(0.5.dp, BetterRailTheme.colors.text.copy(alpha = 0.08f), shape)
            .clickable(role = Role.Button, onClick = onOpen)
            .clearAndSetSemantics { contentDescription = spoken }
            .padding(horizontal = 12.dp, vertical = 9.dp),
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(ltr(chip.line), style = TextStyle(fontFamily = Heebo, fontWeight = FontWeight.ExtraBold, fontSize = 16.sp), color = fill.text, maxLines = 1)
            Spacer(Modifier.weight(1f))
            if (chip.live) LiveSignal(fill.text)
        }
        Minutes(chip.minutes, fill.text, inline = true)
    }
}

/** "7 min after you arrive" or "in 7 min"; "Now" for a departure this minute */
@Composable
internal fun spokenWhen(minutes: Int, isBeforeArrival: Boolean): String = when {
    minutes == 0 -> stringResource(R.string.buses_now)
    isBeforeArrival -> stringResource(R.string.buses_afterArrival, minutes.toString())
    else -> stringResource(R.string.buses_inMinutes, minutes.toString())
}

/**
 * The minutes to a departure, large, or "Now". [inline] puts "min" beside the number, as on a tile; else it goes under
 * it, as on the board.
 */
@Composable
internal fun Minutes(minutes: Int, color: Color, inline: Boolean, live: Boolean = false) {
    val number = TextStyle(fontFamily = Heebo, fontWeight = FontWeight.Bold, fontSize = if (inline) 28.sp else 30.sp, lineHeight = if (inline) 32.sp else 32.sp, fontFeatureSettings = "tnum")
    val unit = TextStyle(fontFamily = Heebo, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, lineHeight = 14.sp)
    val now = TextStyle(fontFamily = Heebo, fontWeight = FontWeight.Bold, fontSize = 22.sp, lineHeight = 28.sp)
    if (inline) {
        Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
            if (minutes == 0) {
                Text(stringResource(R.string.buses_now), style = now, color = color, maxLines = 1)
            } else {
                Text("$minutes", style = number, color = color, maxLines = 1, modifier = Modifier.alignByBaseline())
                Text(stringResource(R.string.buses_minShort), style = unit, color = color, maxLines = 1, modifier = Modifier.alignByBaseline())
            }
        }
    } else {
        Column(horizontalAlignment = Alignment.End) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                if (live) LiveSignal(color)
                if (minutes == 0) {
                    Text(stringResource(R.string.buses_now), style = now, color = color, maxLines = 1)
                } else {
                    Text("$minutes", style = number, color = color, maxLines = 1)
                }
            }
            if (minutes > 0) Text(stringResource(R.string.buses_minShort), style = unit, color = color, maxLines = 1)
        }
    }
}

/** The waves of a departure that follows the bus's position, pulsing */
@Composable
internal fun LiveSignal(color: Color) {
    val pulse by rememberInfiniteTransition(label = "live").animateFloat(
        initialValue = 1f,
        targetValue = 0.35f,
        animationSpec = infiniteRepeatable(tween(900), RepeatMode.Reverse),
        label = "livePulse",
    )
    TintedIcon(R.drawable.ic_live, color, 12.dp, Modifier.alpha(pulse), contentDescription = stringResource(R.string.buses_live))
}

/** A line's fill from the server's "#RRGGBB", and the text that reads on it */
internal data class BusColors(val background: Color, val text: Color)

@Composable
internal fun busColors(hex: String?): BusColors {
    val rgb = BusBadge.rgb(hex)
    val fill = if (rgb != null) Color(0xFF000000L or rgb.toLong()) else if (BetterRailTheme.colors.isDark) Color(0xFF8E8E93) else Color(0xFF555555)
    return BusColors(fill, if (rgb != null && BusBadge.isBright(rgb)) Color.Black else Color.White)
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

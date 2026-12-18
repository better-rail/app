package com.betterrail.ui.buses

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.layout
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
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
import com.betterrail.data.buses.BusesRepository
import com.betterrail.data.buses.InlineBuses
import com.betterrail.data.buses.StationBuses
import com.betterrail.data.buses.TransitApp
import com.betterrail.data.cache.QueryState
import com.betterrail.data.prefs.SavedBusLine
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
    /** The lines the rider chose at this station */
    val saved: List<SavedBusLine> = emptyList(),
    val loading: Boolean = false,
    /** The last fetch failed and there's nothing to show */
    val failed: Boolean = false,
    /** The app the rider opens lines and stops in; null until they choose one */
    val transitApp: TransitApp? = null,
)

/** A train station's bus departures and the rider's lines there, for route details' line and its sheet. */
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

    val ui: StateFlow<BusesUi> = combine(query, repository.saved(stationId), userData.settings) { state, saved, settings ->
        val app = TransitApp.fromId(settings.transitApp)
        if (state == null) {
            last = null
            BusesUi(saved = saved, transitApp = app)
        } else {
            val fresh = state.data
            if (fresh != null) last = fresh
            val buses = fresh ?: if (state.error == null) last else null
            val failed = buses == null && state.error != null && !state.isFetching
            BusesUi(buses, saved, loading = buses == null && !failed, failed = failed, transitApp = app)
        }
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), BusesUi())

    fun show(time: Long?) {
        askTime.value = time
    }

    fun retry() = repository.retry()

    fun toggle(line: BusLine) {
        viewModelScope.launch {
            val saved = repository.toggle(stationId, line)
            // The station isn't sent (Analytics: never station ids)
            Analytics.track(if (saved) "bus_line_saved" else "bus_line_removed", mapOf("line" to line.line))
        }
    }

    /** The app lines and stops open in from now on; Settings can change it, or go back to asking */
    fun choose(app: TransitApp) {
        viewModelScope.launch { userData.updateSettings { it.copy(transitApp = app.id) } }
    }
}

/**
 * The buses leaving the station the rider gets off at: one quiet line of the station's own card in route details,
 * from Israel Railways' onward-transport data (iOS: `RouteBusesBlock`). Until the rider chooses lines it only offers
 * to choose; then it lists theirs, two to a row, each with its number and next departure. Tapping it opens the sheet
 * with every line.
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

    val time = { ms: Long -> DateFormatting.time(epochToIsrael(ms), twelveHour) }
    // The server starts the window now for a train that already arrived
    val around = (ui.buses?.time ?: askTime)?.let(time)

    BusesLine(BusLines.inline(ui.buses, ui.saved), around, time) {
        haptics.perform(HapticFeedbackType.ContextClick)
        Analytics.track("buses_sheet_opened")
        showSheet = true
    }
    if (showSheet) {
        BusesSheet(
            ui = ui,
            stationName = stationName,
            around = around,
            time = time,
            language = language,
            onToggle = {
                haptics.perform(HapticFeedbackType.ContextClick)
                viewModel.toggle(it)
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

/**
 * A small tray hanging off the destination station's card, a mini of the change block (iOS `RouteBusesBlock`): on
 * `RouteStationRow`'s columns, nothing under the time, a bus node as large as a passing stop's circle on the
 * timeline's track under the train glyph, and what it says starting where the station's name does.
 */
@Composable
private fun BusesLine(state: InlineBuses, around: String?, time: (Long) -> String, onOpen: () -> Unit) {
    if (state == InlineBuses.Hidden) return
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val track = 42.5.dp
    Row(
        Modifier.fillMaxWidth().background(colors.secondaryBackground).padding(start = 32.dp, end = 12.dp, bottom = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Spacer(Modifier.weight(0.4f))
        Spacer(Modifier.width(track))
        Row(
            Modifier
                .weight(1f)
                // Back over the glyph's column, which the row measures as the card does
                .layout { measurable, constraints ->
                    val extra = track.roundToPx()
                    val width = constraints.maxWidth + extra
                    val placeable = measurable.measure(constraints.copy(minWidth = width, maxWidth = width))
                    layout(constraints.maxWidth, placeable.height) { placeable.placeRelative(-extra, 0) }
                }
                .clip(RoundedCornerShape(21.dp))
                .background(colors.secondaryLighter)
                .clickable(onClick = onOpen)
                .padding(vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.width(track), contentAlignment = Alignment.Center) {
                // The change block's circle, small
                Box(Modifier.size(30.dp).background(colors.secondary, CircleShape), contentAlignment = Alignment.Center) {
                    TintedIcon(R.drawable.ic_bus, Color.White, 16.dp)
                }
            }
            Box(Modifier.weight(1f).padding(start = 16.dp, top = 2.dp, bottom = 2.dp)) {
                when (state) {
                    InlineBuses.Hidden -> Unit
                    InlineBuses.Prompt -> Text(stringResource(R.string.buses_choose), style = skin.label(15f, FontWeight.Medium), color = colors.text, maxLines = 1)
                    is InlineBuses.Lines -> {
                        val title = stringResource(R.string.buses_title)
                        val spoken = state.chips.joinToString(", ") { "${it.line} ${time(it.time)}" }
                        // Two to a row, in halves of the tray, so a chip starts at the same place whatever the others say
                        Column(
                            Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = "$title: $spoken" },
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            state.chips.chunked(2).forEach { pair ->
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    pair.forEach { chip -> Chip(chip, time(chip.time), Modifier.weight(1f)) }
                                    if (pair.size == 1) Spacer(Modifier.weight(1f))
                                }
                            }
                        }
                    }
                    InlineBuses.NoDepartures -> Text(
                        if (around != null) stringResource(R.string.buses_noDepartures, around) else stringResource(R.string.buses_noUpcoming),
                        style = skin.label(13.5f),
                        // The label grey is too faint on the tray's tint
                        color = colors.text.copy(alpha = 0.7f),
                        maxLines = 2,
                    )
                }
            }
            TintedIcon(Icons.AutoMirrored.Filled.KeyboardArrowRight, colors.text.copy(alpha = 0.35f), 16.dp, Modifier.padding(start = 4.dp, end = 8.dp))
        }
    }
}

/** One of the rider's lines: only the number and the next departure, the time in the passing stops' size. */
@Composable
private fun Chip(chip: BusChip, time: String, modifier: Modifier = Modifier) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
        LineBadge(chip.line, chip.color, size = 13f)
        Text(time, style = TextStyle(fontFamily = Heebo, fontWeight = FontWeight.SemiBold, fontSize = 15.sp), color = BetterRailTheme.colors.text, maxLines = 1)
    }
}

/**
 * A bus line's number on its operator's brand colour ([color], "#RRGGBB"), as on the bus's own sign. A line whose
 * operator has no colour (or a saved line that isn't running) gets the timeline glyphs' grey. Every badge of a [size]
 * (the digits' sp) is as wide as the others, so what follows one starts at the same place on every row; a long number
 * ("142א") is set smaller inside it.
 */
@Composable
internal fun LineBadge(line: String, color: String?, size: Float = 16f) {
    val rgb = BusBadge.rgb(color)
    val fill = if (rgb != null) Color(0xFF000000L or rgb.toLong()) else if (BetterRailTheme.colors.isDark) Color(0xFF8E8E93) else Color(0xFF555555)
    val text = if (rgb != null && BusBadge.isBright(rgb)) Color.Black else Color.White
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

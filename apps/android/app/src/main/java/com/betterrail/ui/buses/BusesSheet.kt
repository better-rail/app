package com.betterrail.ui.buses

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.widget.Toast
import androidx.annotation.StringRes
import androidx.annotation.DrawableRes
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material3.Icon
import com.betterrail.ui.components.FloatingDropdownMenu
import com.betterrail.ui.components.FloatingMenuItem
import com.betterrail.ui.components.LoadingIndicator
import com.betterrail.ui.components.rememberFloatingMenuColors
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.ripple
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.graphics.SolidColor
import androidx.core.net.toUri
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.betterrail.R
import com.betterrail.data.buses.BoardRow
import com.betterrail.data.buses.BusLines
import com.betterrail.data.buses.BusLinks
import com.betterrail.data.buses.StationBuses
import com.betterrail.data.buses.TransitApp
import com.betterrail.data.buses.TransitAppPicker
import com.betterrail.data.buses.BusStop
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.telemetry.Analytics
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.formSheet
import kotlinx.coroutines.delay

/** The app's name, as its makers write it */
@get:StringRes
internal val TransitApp.title: Int
    get() = when (this) {
        TransitApp.Moovit -> R.string.buses_app_moovit
        TransitApp.BusNearby -> R.string.buses_app_busNearby
        TransitApp.GoogleMaps -> R.string.buses_app_googleMaps
        TransitApp.Egg -> R.string.buses_app_egg
        TransitApp.RavPass -> R.string.buses_app_ravPass
    }

/**
 * The buses leaving a train station's stops in the hour after a train's arrival there: every line by the stop it leaves
 * from, a settings-style group each, with a line search (iOS: `BusesSheet`). The star on a row puts its line in route details. A tap opens a
 * row in place, with the line's later times and the line in the rider's transit app: the first tap there asks which
 * app, and remembers it; the pill's chevron asks again, and picks another.
 */
@Composable
internal fun BusesSheet(
    ui: BusesUi,
    stationName: String,
    time: (Long) -> String,
    language: AppLanguage,
    onExpand: () -> Unit,
    /** The row, and the buses it was listed from: a refresh may have moved on since */
    onFavorite: (BoardRow, StationBuses) -> Unit,
    onChooseApp: (TransitApp) -> Unit,
    onRetry: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    var expandedRow by rememberSaveable { mutableStateOf<String?>(null) }
    val buses = ui.buses

    val actions = rememberBusActions(language, onChooseApp)

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.formSheet,
        // The standard handle without most of its 22 dp margins: everything above the list stays put as it scrolls
        dragHandle = { Box(Modifier.padding(vertical = 10.dp).size(width = 32.dp, height = 4.dp).background(colors.placeholder, CircleShape)) },
        // The list runs under the navigation bar, and stops at the keyboard
        contentWindowInsets = { WindowInsets.statusBars.union(WindowInsets.ime) },
    ) {
        var query by rememberSaveable { mutableStateOf("") }
        // Full height whatever it lists, so the sheet doesn't shrink under the keyboard as a search narrows it
        Column(Modifier.fillMaxHeight().padding(horizontal = 16.dp)) {
            Text(
                stringResource(R.string.buses_board_title, stationName),
                style = skin.heading(20f),
                color = colors.text,
                // A long station name shrinks to stay on the line
                autoSize = TextAutoSize.StepBased(15.sp, 20.sp),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(horizontal = 4.dp).padding(bottom = 10.dp).semantics { heading() },
            )
            SearchField(query) { query = it }
            when {
                ui.failed -> Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                    Message(stringResource(R.string.buses_unavailable))
                    TextButton(onClick = onRetry) {
                        Text(stringResource(R.string.common_tryAgain), style = skin.label(16f, FontWeight.Medium), color = colors.accentText)
                    }
                }
                buses == null -> if (ui.loading) {
                    Box(Modifier.fillMaxWidth().padding(vertical = 32.dp), contentAlignment = Alignment.Center) {
                        LoadingIndicator(Modifier.size(56.dp), color = colors.dim)
                    }
                } else {
                    // A train too far off to ask about
                    Message(stringResource(R.string.buses_noBuses))
                }
                else -> Stops(
                    buses = buses,
                    query = query,
                    favorites = remember(ui.favorites, buses) { BusLines.starredRows(ui.favorites, buses) },
                    expandedRow = expandedRow,
                    preferred = ui.transitApp,
                    time = time,
                    onToggle = { row ->
                        val opens = expandedRow != row.id
                        expandedRow = if (opens) row.id else null
                        if (opens) onExpand()
                    },
                    onFavorite = { onFavorite(it, buses) },
                    actions = actions,
                )
            }
        }
    }
}

/** Each stop with its lines, narrowed by the search. A big station has a hundred rows, so only the ones on screen are built. */
@Composable
private fun Stops(
    buses: StationBuses,
    query: String,
    favorites: Set<String>,
    expandedRow: String?,
    preferred: TransitApp?,
    time: (Long) -> String,
    onToggle: (BoardRow) -> Unit,
    onFavorite: (BoardRow) -> Unit,
    actions: BusActions,
) {
    val stops = remember(buses, query) { BusLines.stopList(buses, query) }
    // The farther stops, once the rider asks for them
    var showsMore by rememberSaveable { mutableStateOf(false) }
    val sections = if (showsMore) stops.all else stops.near
    if (sections.isEmpty()) {
        Message(stringResource(if (buses.departures.isEmpty()) R.string.buses_noBuses else R.string.buses_noResults))
        return
    }
    val list = rememberLazyListState()
    // Another search starts from its first match
    var listedQuery by rememberSaveable { mutableStateOf(query) }
    LaunchedEffect(query) {
        if (query != listedQuery) list.scrollToItem(0)
        listedQuery = query
    }
    // Scrolling the matches puts the keyboard away, as on iOS
    val keyboard = LocalSoftwareKeyboardController.current
    val dragged by list.interactionSource.collectIsDraggedAsState()
    LaunchedEffect(dragged) { if (dragged) keyboard?.hide() }
    val bottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    LazyColumn(state = list, contentPadding = PaddingValues(bottom = 16.dp + bottom)) {
        sections.forEach { section ->
            // Pinned over its lines: a stop can have fifty, and several stops share a name
            stickyHeader(key = section.stop.code, contentType = "stop") { StopHeader(section.stop) }
            itemsIndexed(section.rows, key = { _, row -> row.id }, contentType = { _, _ -> "line" }) { index, row ->
                val top = if (index == 0) 16.dp else 0.dp
                val end = if (index == section.rows.lastIndex) 16.dp else 0.dp
                // The rows of a stop make one [BusGroup]
                Column(
                    Modifier
                        .padding(bottom = end / 2)
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(topStart = top, topEnd = top, bottomStart = end, bottomEnd = end))
                        .background(BetterRailTheme.colors.secondaryBackground),
                ) {
                    if (index > 0) BusSeparator()
                    BoardRowItem(
                        row = row,
                        isExpanded = expandedRow == row.id,
                        isFavorite = row.id in favorites,
                        preferred = preferred,
                        time = time,
                        onToggle = { onToggle(row) },
                        onFavorite = { onFavorite(row) },
                        actions = actions,
                    )
                }
            }
        }
        if (!showsMore && stops.more.isNotEmpty()) {
            item(key = "moreStops", contentType = "moreStops") {
                TextButton(onClick = { showsMore = true }, modifier = Modifier.fillMaxWidth().padding(top = 4.dp)) {
                    Text(
                        stringResource(R.string.buses_moreStops, stops.more.size.toString()),
                        style = BetterRailTheme.skin.label(16f, FontWeight.Medium),
                        color = BetterRailTheme.colors.accentText,
                    )
                }
            }
        }
    }
}

/** A stop's name over its lines, with the number on its sign at the end of the line */
@Composable
private fun StopHeader(stop: BusStop) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val code = stringResource(R.string.buses_stopCode, stop.code)
    Row(
        Modifier
            .fillMaxWidth()
            // The sheet's own colour, so the lines pass under it
            .background(colors.formSheet)
            .semantics(mergeDescendants = true) { heading() }
            .padding(horizontal = 12.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        // A long name wraps: its end is often what tells two stops apart
        Text(
            stop.name.ifEmpty { code },
            style = skin.label(16.5f, FontWeight.SemiBold),
            color = colors.text,
            modifier = Modifier.weight(1f).alignByBaseline(),
        )
        // The number on the stop's sign, spelled out for TalkBack
        if (stop.name.isNotEmpty()) {
            Text(
                stop.code.toString(),
                style = skin.label(14f),
                color = colors.label,
                modifier = Modifier.alignByBaseline().semantics { contentDescription = code },
            )
        }
    }
}

@Composable
private fun SearchField(query: String, onChange: (String) -> Unit) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val keyboard = LocalSoftwareKeyboardController.current
    val placeholder = stringResource(R.string.buses_search)
    BasicTextField(
        value = query,
        onValueChange = onChange,
        singleLine = true,
        textStyle = skin.label(16f).copy(color = colors.text),
        cursorBrush = SolidColor(colors.primary),
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { keyboard?.hide() }),
        modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp).semantics { contentDescription = placeholder },
        decorationBox = { field ->
            Row(
                Modifier.fillMaxWidth().height(48.dp).background(colors.secondaryBackground, RoundedCornerShape(12.dp)).padding(start = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                TintedIcon(Icons.Filled.Search, colors.dim, 20.dp)
                Box(Modifier.weight(1f).padding(horizontal = 8.dp), contentAlignment = Alignment.CenterStart) {
                    if (query.isEmpty()) Text(placeholder, style = skin.label(16f), color = colors.dim, maxLines = 1)
                    field()
                }
                if (query.isNotEmpty()) {
                    IconButton(onClick = { onChange("") }) {
                        TintedIcon(Icons.Filled.Close, colors.dim, 18.dp, contentDescription = stringResource(R.string.buses_clearSearch))
                    }
                }
            }
        },
    )
}

/**
 * A line on the buses sheet, under its stop (iOS `BusBoardRow`): a [BusRow] with a star that puts the line in route details. A tap opens
 * it in place, with the line's later times and the operator, then the line in another app: the tap itself never leaves
 * the app.
 */
@Composable
private fun BoardRowItem(
    row: BoardRow,
    isExpanded: Boolean,
    isFavorite: Boolean,
    preferred: TransitApp?,
    time: (Long) -> String,
    onToggle: () -> Unit,
    onFavorite: () -> Unit,
    actions: BusActions,
) {
    val relocation = remember { BringIntoViewRequester() }
    // An opened row near the sheet's edge scrolls its actions into view
    LaunchedEffect(isExpanded) {
        if (isExpanded) {
            delay(260)
            relocation.bringIntoView()
        }
    }
    val spoken = spokenRow(row, time)
    val expandHint = stringResource(R.string.buses_expandHint)
    val state = stringResource(if (isExpanded) R.string.buses_expanded else R.string.buses_collapsed)
    Column(Modifier.fillMaxWidth().bringIntoViewRequester(relocation)) {
        // The star stays by the first line while an opened destination wraps under it. No intrinsic height here: it
        // would skip the row's animateContentSize, and the row would snap to its opened height.
        Row(verticalAlignment = Alignment.Top) {
            BusRow(
                row,
                time,
                Modifier
                    .weight(1f)
                    .clickable(onClickLabel = if (isExpanded) null else expandHint, role = Role.Button, onClick = onToggle)
                    .clearAndSetSemantics {
                        contentDescription = spoken
                        stateDescription = state
                    }
                    .padding(start = 12.dp),
                expanded = isExpanded,
            )
            Star(row, isFavorite, onFavorite)
        }
        AnimatedVisibility(isExpanded, enter = fadeIn() + expandVertically(), exit = fadeOut() + shrinkVertically()) {
            BusRowDetails(row, preferred, time, actions, showsStop = false)
        }
    }
}

/**
 * What an opened departure adds under its row, from where the row's text starts: the line's later times, the stop's
 * code and the operator, then a pill that opens the line in another app. On the buses sheet and in route
 * details alike. [showsStop] is off under a stop's own header, which already has its code.
 */
@Composable
internal fun BusRowDetails(row: BoardRow, preferred: TransitApp?, time: (Long) -> String, actions: BusActions, showsStop: Boolean = true) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    Column(Modifier.padding(start = busRowTextInset + 12.dp)) {
        val later = row.later
        // After a departure the rider can't make, "no later ones" would read as if they could
        if (later.isEmpty() && row.isCatchable) {
            Text(stringResource(R.string.buses_noLater), style = skin.label(15f), color = colors.label, modifier = Modifier.padding(end = 12.dp, bottom = 4.dp))
        } else if (later.isNotEmpty()) {
            // Each later departure as a time of its own, in the route's time face, live ones marked as on the row
            // When the rider can't make the row's departure, they can't make these either
            val spokenLater = listOfNotNull(
                stringResource(R.string.buses_laterTimes, later.joinToString(", ") { time(it.time) }),
                if (row.isCatchable) null else stringResource(R.string.buses_hardToCatch),
            ).joinToString(". ")
            FlowRow(
                Modifier.padding(end = 12.dp, bottom = 8.dp).clearAndSetSemantics { contentDescription = spokenLater },
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
                itemVerticalAlignment = Alignment.CenterVertically,
            ) {
                Text(stringResource(R.string.buses_later), style = skin.label(14f), color = colors.label, modifier = Modifier.padding(end = 2.dp))
                later.forEach {
                    Box(Modifier.clip(RoundedCornerShape(8.dp)).background(colors.background).padding(horizontal = 8.dp, vertical = 3.dp)) {
                        BusClock(it, time, dim = !row.isCatchable, size = 15f)
                    }
                }
            }
        }
        // The stop's code, and who runs the line when the title is where it goes
        val stopLine = listOfNotNull(
            row.stop?.takeIf { showsStop }?.let { stringResource(R.string.buses_stopCode, it.code) },
            if (row.line.destination.isEmpty()) null else row.line.operator,
        ).filter { it.isNotEmpty() }.joinToString(" · ")
        if (stopLine.isNotEmpty()) Text(stopLine, style = skin.label(14f), color = colors.label, modifier = Modifier.padding(end = 12.dp, bottom = 12.dp))
        val picker = TransitAppPicker.resolve(actions.installedApps, preferred)
        if (picker != TransitAppPicker.Hidden) {
            OpenLinePill(picker, Modifier.padding(end = 12.dp, bottom = 12.dp)) { app, chosen -> actions.openLine(row, app, chosen) }
        }
    }
}

@Composable
private fun Star(row: BoardRow, isFavorite: Boolean, onFavorite: () -> Unit) {
    val colors = BetterRailTheme.colors
    // With its stop: the line has a star of its own at each
    val label = listOfNotNull(
        stringResource(if (isFavorite) R.string.buses_unfavorite else R.string.buses_favorite),
        stringResource(R.string.buses_line, row.line.line),
        row.stop?.name,
    ).joinToString(", ")
    Box(
        Modifier
            .size(48.dp)
            // A one-line row's end takes the tap, and the ripple stays a circle round the star, as an icon button's
            .clickable(
                interactionSource = null,
                indication = ripple(bounded = false, radius = 20.dp),
                role = Role.Button,
                onClick = onFavorite,
            )
            .semantics {
                contentDescription = label
                selected = isFavorite
            },
        contentAlignment = Alignment.Center,
    ) {
        if (isFavorite) {
            // The favorite routes' star
            TintedIcon(Icons.Filled.Star, colors.yellow, 22.dp)
        } else {
            TintedIcon(R.drawable.ic_star_outline, colors.label, 22.dp)
        }
    }
}

/** A tonal pill of the opened card, in the floating menus' lifted tint; its segments are the taps */
@Composable
private fun ActionPill(modifier: Modifier = Modifier, content: @Composable RowScope.() -> Unit) {
    val style = rememberFloatingMenuColors()
    Row(
        modifier
            .height(40.dp)
            .clip(CircleShape)
            .background(style.container)
            .border(1.dp, style.border, CircleShape),
        verticalAlignment = Alignment.CenterVertically,
        content = content,
    )
}

/** One tap of an [ActionPill]: an icon and its label */
@Composable
private fun PillSegment(label: String, @DrawableRes icon: Int, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val style = rememberFloatingMenuColors()
    Row(
        modifier
            .fillMaxHeight()
            .clickable(role = Role.Button, onClick = onClick)
            .padding(start = 12.dp, end = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        TintedIcon(icon, style.iconTint, 18.dp)
        Text(
            label,
            style = BetterRailTheme.skin.label(15f, FontWeight.Medium),
            color = BetterRailTheme.colors.text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/**
 * The line in the rider's transit app: hidden if none are installed, a direct button if only one is, and a split pill
 * (or picker menu until they choose) when several are installed.
 */
@Composable
private fun OpenLinePill(
    picker: TransitAppPicker,
    modifier: Modifier = Modifier,
    onOpen: (TransitApp, Boolean) -> Unit,
) {
    when (picker) {
        TransitAppPicker.Hidden -> Unit
        is TransitAppPicker.Direct -> {
            val label = stringResource(R.string.buses_openIn, stringResource(picker.app.title))
            Box(modifier) {
                ActionPill {
                    PillSegment(label, R.drawable.ic_open_in_app) { onOpen(picker.app, false) }
                }
            }
        }
        is TransitAppPicker.Menu -> {
            var menuOpen by remember { mutableStateOf(false) }
            val style = rememberFloatingMenuColors()
            val choose = stringResource(R.string.buses_openInApp)
            val preferred = picker.preferred
            val label = preferred?.let { stringResource(R.string.buses_openIn, stringResource(it.title)) } ?: choose
            Box(modifier) {
                ActionPill {
                    // The label gives way first, so the chevron always keeps its width
                    PillSegment(label, R.drawable.ic_open_in_app, Modifier.weight(1f, fill = false)) {
                        // Straight into the rider's app; before they chose one, the menu asks
                        if (preferred != null) onOpen(preferred, false) else menuOpen = true
                    }
                    if (preferred != null) {
                        Box(Modifier.width(1.dp).height(20.dp).background(style.border))
                        Box(
                            Modifier
                                .fillMaxHeight()
                                .clickable(onClickLabel = choose, role = Role.DropdownList) { menuOpen = true }
                                .semantics { contentDescription = choose }
                                .padding(start = 6.dp, end = 10.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(Icons.Filled.KeyboardArrowDown, contentDescription = null, tint = style.iconTint, modifier = Modifier.size(20.dp))
                        }
                    }
                }
                FloatingDropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                    picker.apps.forEach { app ->
                        FloatingMenuItem(
                            label = stringResource(app.title),
                            onClick = {
                                menuOpen = false
                                onOpen(app, true)
                            },
                            modifier = Modifier.semantics { selected = app == preferred },
                            icon = if (app == preferred) Icons.Filled.Check else null,
                        )
                    }
                }
            }
        }
    }
}

/** What a departure's details open: the line in an installed transit app */
internal class BusActions(
    /** The transit apps currently installed on this phone, in menu order */
    val installedApps: List<TransitApp>,
    /** The row's line, in the app; `chosen` is a pick from the menu, which becomes the rider's app */
    val openLine: (BoardRow, TransitApp, Boolean) -> Unit,
)

@Composable
internal fun rememberBusActions(language: AppLanguage, onChooseApp: (TransitApp) -> Unit): BusActions {
    val context = LocalContext.current
    val choose by rememberUpdatedState(onChooseApp)
    var installedApps by remember(context) { mutableStateOf(installedTransitApps(context)) }
    var skipInitialResume by remember(context) { mutableStateOf(true) }
    LifecycleResumeEffect(context) {
        if (skipInitialResume) skipInitialResume = false else installedApps = installedTransitApps(context)
        onPauseOrDispose {}
    }
    return remember(context, language, installedApps) {
        BusActions(
            installedApps = installedApps,
            openLine = { row, app, chosen ->
                if (chosen) choose(app)
                Analytics.track("bus_opened_in_app", mapOf("app" to app.id, "kind" to "line"))
                if (!openLinks(context, BusLinks.line(row.line, row.stop, app, language), app)) {
                    Toast.makeText(context, R.string.common_error, Toast.LENGTH_SHORT).show()
                }
            },
        )
    }
}

private fun installedTransitApps(context: Context): List<TransitApp> =
    TransitApp.entries.filter { context.packageManager.getLaunchIntentForPackage(it.packageName) != null }

@Composable
private fun Message(text: String) {
    Text(
        text,
        style = BetterRailTheme.skin.label(16f),
        color = BetterRailTheme.colors.dim,
        textAlign = TextAlign.Center,
        modifier = Modifier.fillMaxWidth().padding(vertical = 20.dp),
    )
}

/**
 * Opens the first of [links] something on the phone takes, the app itself before the browser: each link addressed to
 * [app]'s package, then (for an app whose links only reach its website's front door) the installed app itself, and
 * only then the links as they are, which is the browser when the app isn't installed.
 */
private fun openLinks(context: Context, links: List<String>, app: TransitApp): Boolean {
    if (links.any { view(context, it, app.packageName) }) return true
    if (app.hasOnlyHomeLink && launch(context, app.packageName)) return true
    return links.any { view(context, it, null) }
}

private fun view(context: Context, link: String, packageName: String?): Boolean = start(context, Intent(Intent.ACTION_VIEW, link.toUri()).setPackage(packageName))

/** The app's own launcher entry: found by its package alone, so it needs no package visibility */
private fun launch(context: Context, packageName: String): Boolean =
    start(context, Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(packageName))

private fun start(context: Context, intent: Intent): Boolean = try {
    context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    true
} catch (e: ActivityNotFoundException) {
    false
} catch (e: SecurityException) {
    // An activity that isn't exported to us
    false
}

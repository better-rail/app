package com.betterrail.ui.buses

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.widget.Toast
import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.IconButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.net.toUri
import com.betterrail.R
import com.betterrail.data.buses.BoardRow
import com.betterrail.data.buses.BusLine
import com.betterrail.data.buses.BusLines
import com.betterrail.data.buses.BusLinks
import com.betterrail.data.buses.BusStop
import com.betterrail.data.buses.StationBuses
import com.betterrail.data.buses.TransitApp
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
 * The buses leaving a train station's stops in the 30 minutes after a train's [arrival] there (epoch ms; [now] is the
 * screen's clock), as a departure board by time (iOS: `BusesSheet`). A tap opens a row in place, with walking
 * directions to its stop and the line in the rider's transit app: the first tap there asks which app, and remembers
 * it (Settings changes it); a long press asks again. A line the rider opens joins the station's recent lines, which
 * route details puts first.
 */
@Composable
internal fun BusesSheet(
    ui: BusesUi,
    stationName: String,
    arrival: Long,
    now: Long,
    time: (Long) -> String,
    language: AppLanguage,
    onExpand: (BusLine) -> Unit,
    onChooseApp: (TransitApp) -> Unit,
    onRetry: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val context = LocalContext.current
    var query by rememberSaveable { mutableStateOf("") }
    var searching by rememberSaveable { mutableStateOf(false) }
    var expandedRow by rememberSaveable { mutableStateOf<String?>(null) }
    val isBeforeArrival = arrival > now

    // Opens the links in the app; `chosen` is a pick from the menu, which becomes the rider's app
    val openLine = { row: BoardRow, app: TransitApp, chosen: Boolean ->
        if (chosen) onChooseApp(app)
        Analytics.track("bus_opened_in_app", mapOf("app" to app.id, "kind" to "line"))
        val links = BusLinks.line(row.line, row.stop, app, language)
        if (!openLinks(context, links, app)) Toast.makeText(context, R.string.common_error, Toast.LENGTH_SHORT).show()
    }
    val directions = { stop: BusStop ->
        Analytics.track("bus_opened_in_app", mapOf("app" to "maps", "kind" to "directions"))
        if (!openDirections(context, stop)) Toast.makeText(context, R.string.common_error, Toast.LENGTH_SHORT).show()
    }

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = colors.formSheet) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(top = 4.dp, bottom = 32.dp).navigationBarsPadding()) {
            Row(Modifier.padding(bottom = 12.dp), verticalAlignment = Alignment.Top) {
                Column(Modifier.weight(1f)) {
                    Text(stringResource(R.string.buses_board_title, stationName), style = skin.heading(24f), color = colors.text)
                    // The server starts the window now for a train that already arrived
                    val start = ui.buses?.time ?: maxOf(arrival, now)
                    Text(
                        if (isBeforeArrival) stringResource(R.string.buses_board_afterArrival, ltr(time(start))) else stringResource(R.string.buses_board_next),
                        style = skin.label(15f),
                        color = colors.dim,
                        modifier = Modifier.padding(top = 2.dp),
                    )
                }
                IconButton(onClick = {
                    searching = !searching
                    if (!searching) query = ""
                }) {
                    if (searching) {
                        TintedIcon(Icons.Filled.Close, colors.text, 22.dp, contentDescription = stringResource(R.string.common_close))
                    } else {
                        TintedIcon(Icons.Filled.Search, colors.text, 22.dp, contentDescription = stringResource(R.string.buses_search))
                    }
                }
            }
            if (searching) SearchField(query) { query = it }

            val buses = ui.buses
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
                else -> Board(
                    buses = buses,
                    query = query,
                    isBeforeArrival = isBeforeArrival,
                    expandedRow = expandedRow,
                    preferred = ui.transitApp,
                    time = time,
                    onToggle = { row ->
                        val opens = expandedRow != row.id
                        expandedRow = if (opens) row.id else null
                        if (opens) onExpand(row.line)
                    },
                    onDirections = directions,
                    onOpen = openLine,
                )
            }
        }
    }
}

@Composable
private fun Board(
    buses: StationBuses,
    query: String,
    isBeforeArrival: Boolean,
    expandedRow: String?,
    preferred: TransitApp?,
    time: (Long) -> String,
    onToggle: (BoardRow) -> Unit,
    onDirections: (BusStop) -> Unit,
    /** The row, the app, and whether the rider just picked the app */
    onOpen: (BoardRow, TransitApp, Boolean) -> Unit,
) {
    val rows = remember(buses, query) { BusLines.board(BusLines.search(buses, query)) }
    if (rows.isEmpty()) {
        Message(stringResource(if (query.isBlank()) R.string.buses_noBuses else R.string.buses_noResults))
        return
    }
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        rows.forEach { row ->
            androidx.compose.runtime.key(row.id) {
                BoardRowCard(
                    row = row,
                    isBeforeArrival = isBeforeArrival,
                    isExpanded = expandedRow == row.id,
                    preferred = preferred,
                    time = time,
                    onToggle = { onToggle(row) },
                    onDirections = onDirections,
                    onOpen = { app, chosen -> onOpen(row, app, chosen) },
                )
            }
        }
    }
}

/**
 * A departure on the board, as a card tinted with the line's colour (iOS `BusBoardRow`): its number on that colour,
 * where it goes, the time and the walk to the stop, and how many minutes after the board's start it leaves, large, in
 * green when it follows the bus. A tap opens the card in place, with walking directions to the stop and the line in
 * another app: the tap itself never leaves the app. A departure the rider can't walk to in time shows faded.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun BoardRowCard(
    row: BoardRow,
    isBeforeArrival: Boolean,
    isExpanded: Boolean,
    preferred: TransitApp?,
    time: (Long) -> String,
    onToggle: () -> Unit,
    onDirections: (BusStop) -> Unit,
    onOpen: (TransitApp, Boolean) -> Unit,
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val fill = busColors(row.line.color)
    val line = row.line
    val shape = RoundedCornerShape(22.dp)
    val relocation = remember { BringIntoViewRequester() }
    // An opened row near the sheet's edge scrolls its actions into view
    LaunchedEffect(isExpanded) {
        if (isExpanded) {
            delay(260)
            relocation.bringIntoView()
        }
    }
    // Where it goes; a line the rail API names no destination for is known by its operator
    val title = line.destination.ifEmpty { line.operator ?: stringResource(R.string.buses_line, ltr(line.line)) }
    val walk = row.stop?.walkMinutes
    val then = row.later.firstOrNull()?.let { stringResource(R.string.buses_then, ltr(time(it.time))) }
    val hardToCatch = stringResource(R.string.buses_hardToCatch)
    val spoken = listOfNotNull(
        listOfNotNull(stringResource(R.string.buses_line, line.line), line.destination.ifEmpty { null }).joinToString(", "),
        walk?.let { stringResource(R.string.buses_walk, it.toString()) },
        "${spokenWhen(row.minutes, isBeforeArrival)}, ${time(row.departure.time)}",
        if (row.departure.live) stringResource(R.string.buses_live) else null,
        if (row.isCatchable) null else hardToCatch,
        row.later.firstOrNull()?.let { stringResource(R.string.buses_then, time(it.time)) },
    ).joinToString(". ")
    val expandHint = stringResource(R.string.buses_expandHint)

    Column(
        Modifier
            .fillMaxWidth()
            .bringIntoViewRequester(relocation)
            .clip(shape)
            .background(colors.secondaryBackground)
            .background(fill.background.copy(alpha = if (colors.isDark) 0.3f else 0.12f))
            .alpha(if (row.isCatchable) 1f else 0.55f),
    ) {
        Row(
            Modifier
                .fillMaxWidth()
                .clickable(onClickLabel = if (isExpanded) null else expandHint, role = Role.Button, onClick = onToggle)
                .clearAndSetSemantics {
                    contentDescription = spoken
                    if (isExpanded) stateDescription = expandHint
                }
                .padding(horizontal = 12.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            LineBadge(line.line, line.color, size = 19f)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(title, style = skin.label(17f, FontWeight.SemiBold), color = colors.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
                // The clock time, the walk to the stop, and the line's next departure or that the walk is longer than the wait
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    val detail = skin.label(13.5f)
                    Text(ltr(time(row.departure.time)), style = skin.label(13.5f, FontWeight.SemiBold), color = colors.label, maxLines = 1, softWrap = false)
                    if (walk != null) {
                        Dot()
                        TintedIcon(R.drawable.ic_walk, colors.label, 12.dp)
                        Text(stringResource(R.string.buses_minutes, walk.toString()), style = detail, color = colors.label, maxLines = 1, softWrap = false)
                    }
                    if (!row.isCatchable) {
                        Dot()
                        Text(hardToCatch, style = skin.label(13.5f, FontWeight.SemiBold), color = colors.label, maxLines = 1, softWrap = false)
                    } else if (then != null) {
                        Dot()
                        Text(then, style = detail, color = colors.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
            Minutes(row.minutes, if (row.departure.live) colors.success else colors.text, inline = false, live = row.departure.live)
        }
        AnimatedVisibility(isExpanded, enter = fadeIn() + expandVertically(), exit = fadeOut() + shrinkVertically()) {
            Column(Modifier.padding(start = 12.dp, end = 12.dp, bottom = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                val stopCode = row.stop?.let { stringResource(R.string.buses_stopCode, it.code) }
                // The stop's full name and code, and who runs the line when the title is where it goes
                val stopLine = listOfNotNull(row.stop?.name?.ifEmpty { null }, stopCode, if (line.destination.isEmpty()) null else line.operator)
                    .filter { it.isNotEmpty() }.joinToString(" · ")
                if (stopLine.isNotEmpty()) Text(stopLine, style = skin.label(13.5f), color = colors.label)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    val stop = row.stop
                    if (stop != null && stop.hasLocation) {
                        ActionButton(stringResource(R.string.buses_directions), R.drawable.ic_walk, colors.secondaryBackground, colors.text) { onDirections(stop) }
                    }
                    OpenLineButton(line, preferred, fill, onOpen)
                }
            }
        }
    }
}

@Composable
private fun Dot() {
    Text("·", style = BetterRailTheme.skin.label(13.5f), color = BetterRailTheme.colors.label)
}

/**
 * The line in the rider's transit app, on the line's colour. Until they picked one, a tap shows the apps; after, a tap
 * opens in theirs and a long press shows the apps, theirs checked, to pick another.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun RowScope.OpenLineButton(line: BusLine, preferred: TransitApp?, fill: BusColors, onOpen: (TransitApp, Boolean) -> Unit) {
    var menuOpen by remember { mutableStateOf(false) }
    val label = if (preferred != null) stringResource(R.string.buses_openIn, stringResource(preferred.title)) else stringResource(R.string.buses_openInApp)
    val menuTitle = stringResource(R.string.buses_openLineIn, ltr(line.line))
    Box(Modifier.weight(1f)) {
        ActionLabel(
            label,
            R.drawable.ic_open_in_app,
            fill.background,
            fill.text,
            Modifier.combinedClickable(
                role = Role.Button,
                onLongClickLabel = menuTitle,
                onLongClick = { menuOpen = true },
                onClick = {
                    // Straight into the rider's app; before they chose one, the menu asks
                    if (preferred != null) onOpen(preferred, false)
                    menuOpen = preferred == null
                },
            ),
        )
        DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
            MenuTitle(menuTitle)
            AppItems(preferred) { app ->
                menuOpen = false
                onOpen(app, true)
            }
        }
    }
}

@Composable
private fun RowScope.ActionButton(text: String, @DrawableRes icon: Int, background: Color, content: Color, onClick: () -> Unit) {
    ActionLabel(text, icon, background, content, Modifier.weight(1f).clickable(role = Role.Button, onClick = onClick))
}

/** A capsule with an icon and a word, as wide as it's given */
@Composable
private fun ActionLabel(text: String, @DrawableRes icon: Int, background: Color, content: Color, modifier: Modifier) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 44.dp).clip(CircleShape).background(background).then(modifier).padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
    ) {
        TintedIcon(icon, content, 16.dp)
        // Shrinks to fit a narrow phone's half width, as far as 12sp
        Text(
            text,
            style = BetterRailTheme.skin.label(15f, FontWeight.SemiBold),
            color = content,
            maxLines = 1,
            autoSize = TextAutoSize.StepBased(12.sp, 15.sp),
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f, fill = false),
        )
    }
}

@Composable
private fun SearchField(query: String, onChange: (String) -> Unit) {
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val placeholder = stringResource(R.string.buses_search)
    val clear = stringResource(R.string.common_cancel)
    BasicTextField(
        value = query,
        onValueChange = onChange,
        singleLine = true,
        textStyle = skin.label(16f).copy(color = colors.text),
        cursorBrush = SolidColor(colors.primary),
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        modifier = Modifier.fillMaxWidth().padding(bottom = 12.dp).focusRequester(focus).semantics { contentDescription = placeholder },
        decorationBox = { field ->
            Row(
                Modifier.fillMaxWidth().heightIn(min = 44.dp).background(colors.inputBackground, RoundedCornerShape(10.dp)).padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                TintedIcon(Icons.Filled.Search, colors.dim, 20.dp)
                Box(Modifier.weight(1f).padding(horizontal = 8.dp)) {
                    if (query.isEmpty()) Text(placeholder, style = skin.label(16f), color = colors.placeholder, maxLines = 1)
                    field()
                }
                if (query.isNotEmpty()) {
                    TintedIcon(Icons.Filled.Close, colors.dim, 18.dp, Modifier.clickable { onChange("") }, contentDescription = clear)
                }
            }
        },
    )
}

@Composable
private fun MenuTitle(text: String) {
    Text(
        text,
        style = BetterRailTheme.skin.label(13f, FontWeight.Medium),
        color = BetterRailTheme.colors.label,
        modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
    )
}

/** The five transit apps, the rider's own marked */
@Composable
private fun AppItems(preferred: TransitApp?, onPick: (TransitApp) -> Unit) {
    val accent = BetterRailTheme.colors.accentText
    TransitApp.entries.forEach { app ->
        DropdownMenuItem(
            text = { Text(stringResource(app.title)) },
            trailingIcon = if (app == preferred) ({ Text("✓", color = accent) }) else null,
            onClick = { onPick(app) },
        )
    }
}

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

/** The stop in the maps app the rider picks from the system's own list (with its "always"), else Google Maps' website. */
private fun openDirections(context: Context, stop: BusStop): Boolean {
    val geo = BusLinks.directions(stop) ?: return false
    if (view(context, geo, null)) return true
    val web = BusLinks.directionsWeb(stop) ?: return false
    return view(context, web, null)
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

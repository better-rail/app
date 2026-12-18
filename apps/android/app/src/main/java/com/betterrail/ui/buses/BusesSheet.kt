package com.betterrail.ui.buses

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.widget.Toast
import androidx.annotation.StringRes
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Star
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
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
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import com.betterrail.R
import com.betterrail.data.buses.BusDeparture
import com.betterrail.data.buses.BusLine
import com.betterrail.data.buses.BusLines
import com.betterrail.data.buses.BusLinks
import com.betterrail.data.buses.BusStop
import com.betterrail.data.buses.StationBuses
import com.betterrail.data.buses.TransitApp
import com.betterrail.data.prefs.SavedBusLine
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.telemetry.Analytics
import com.betterrail.ui.components.SettingsDivider
import com.betterrail.ui.components.SettingsGroup
import com.betterrail.ui.components.SettingsGroupTitle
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
 * The buses leaving a train station's stops around a train's arrival there (iOS: `BusesSheet`). The rider's own lines
 * for the station come first, then every line by stop; the star on a line keeps it among theirs, which is also what
 * route details lists under the station. A line or a stop opens in the rider's transit app: the first tap asks which,
 * and remembers it (Settings changes it); a long press asks again.
 */
@Composable
internal fun BusesSheet(
    ui: BusesUi,
    stationName: String,
    around: String?,
    time: (Long) -> String,
    language: AppLanguage,
    onToggle: (BusLine) -> Unit,
    onChooseApp: (TransitApp) -> Unit,
    onRetry: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val context = LocalContext.current
    var query by rememberSaveable { mutableStateOf("") }

    // Opens the links in the app; `chosen` is a pick from the menu, which becomes the rider's app
    val openIn = { links: List<String>, app: TransitApp, kind: String, chosen: Boolean ->
        if (chosen) onChooseApp(app)
        Analytics.track("bus_opened_in_app", mapOf("app" to app.id, "kind" to kind))
        if (!openLinks(context, links, app)) Toast.makeText(context, R.string.common_error, Toast.LENGTH_SHORT).show()
    }

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = colors.formSheet) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(top = 4.dp, bottom = 32.dp).navigationBarsPadding()) {
            Text(stringResource(R.string.buses_title), style = skin.heading(24f), color = colors.text)
            val aroundText = if (around != null) stringResource(R.string.buses_around, around) else null
            val subtitle = listOfNotNull(stationName.takeIf { it.isNotEmpty() }, aroundText).joinToString(" · ")
            Text(subtitle, style = skin.label(15f), color = colors.dim, modifier = Modifier.padding(top = 2.dp, bottom = 12.dp))
            SearchField(query) { query = it }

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
                else -> BusesList(
                    buses = buses,
                    saved = ui.saved,
                    query = query,
                    preferred = ui.transitApp,
                    time = time,
                    onToggle = onToggle,
                    onOpenLine = { line, stop, app, chosen -> openIn(BusLinks.line(line, stop, app, language), app, "line", chosen) },
                    onOpenStop = { stop, app -> openIn(BusLinks.stop(stop, app, language), app, "stop", true) },
                    onDirections = { stop ->
                        Analytics.track("bus_opened_in_app", mapOf("app" to "maps", "kind" to "directions"))
                        if (!openDirections(context, stop)) Toast.makeText(context, R.string.common_error, Toast.LENGTH_SHORT).show()
                    },
                )
            }
        }
    }
}

@Composable
private fun ColumnScope.BusesList(
    buses: StationBuses,
    saved: List<SavedBusLine>,
    query: String,
    preferred: TransitApp?,
    time: (Long) -> String,
    onToggle: (BusLine) -> Unit,
    /** The line, the stop it leaves from when it's running, the app, and whether the rider just picked the app */
    onOpenLine: (BusLine, BusStop?, TransitApp, Boolean) -> Unit,
    onOpenStop: (BusStop, TransitApp) -> Unit,
    onDirections: (BusStop) -> Unit,
) {
    val searching = query.isNotBlank()
    val savedIds = remember(saved) { saved.map { it.id }.toSet() }
    val stops = remember(buses) { buses.stops.associateBy { it.code } }
    val sections = remember(buses, query) { BusLines.stopSections(BusLines.search(buses, query)) }

    // A search looks through every line, the rider's among them
    if (!searching) {
        SettingsGroupTitle(stringResource(R.string.buses_myLines))
        if (saved.isEmpty()) {
            MyLinesSlot()
        } else {
            val mine = remember(buses, saved) { BusLines.myLines(buses, saved) }
            SettingsGroup {
                mine.forEachIndexed { index, line ->
                    if (index > 0) SettingsDivider()
                    // The rider's lines leave from different stops, so each row names its own
                    val stop = stops[line.stopCode]
                    LineRow(line, stop?.name, isSaved = true, preferred = preferred, time = time, onToggle = { onToggle(line) }) { app, chosen ->
                        onOpenLine(line, stop, app, chosen)
                    }
                }
            }
        }
    }

    if (sections.isEmpty()) {
        Message(stringResource(if (searching) R.string.buses_noResults else R.string.buses_noBuses))
        return
    }
    if (!searching) SettingsGroupTitle(stringResource(R.string.buses_allLines))
    sections.forEach { section ->
        val stop = section.stop
        StopHeader(stop, preferred, onDirections = { onDirections(stop) }, onOpen = { app -> onOpenStop(stop, app) })
        SettingsGroup {
            section.lines.forEachIndexed { index, line ->
                if (index > 0) SettingsDivider()
                LineRow(line, null, isSaved = line.id in savedIds, preferred = preferred, time = time, onToggle = { onToggle(line) }) { app, chosen ->
                    onOpenLine(line, stop, app, chosen)
                }
            }
        }
    }
}

@Composable
private fun SearchField(query: String, onChange: (String) -> Unit) {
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
        modifier = Modifier.fillMaxWidth().padding(bottom = 16.dp).semantics { contentDescription = placeholder },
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

/** The stop's name, how far it is and its number, and a menu with directions to it and the apps it opens in. */
@Composable
private fun StopHeader(stop: BusStop, preferred: TransitApp?, onDirections: () -> Unit, onOpen: (TransitApp) -> Unit) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    var menuOpen by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().padding(start = 12.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            val code = stringResource(R.string.buses_stopCode, stop.code)
            Text(if (stop.name.isEmpty()) code else stop.name, style = skin.label(16.5f, FontWeight.SemiBold), color = colors.text)
            val distance = stop.distance
            val details = buildList {
                if (distance != null) add(stringResource(R.string.buses_distance, distance.toString()))
                if (stop.name.isNotEmpty()) add(code)
            }
            if (details.isNotEmpty()) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                    // The walk to it
                    if (distance != null) TintedIcon(R.drawable.ic_walk, colors.label, 13.dp)
                    Text(details.joinToString(" · "), style = skin.label(14f), color = colors.label)
                }
            }
        }
        Box {
            IconButton(onClick = { menuOpen = true }) {
                TintedIcon(Icons.Filled.MoreVert, colors.text, 22.dp, contentDescription = stringResource(R.string.buses_stopActions))
            }
            DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                if (stop.hasLocation) {
                    // Whichever maps app the rider picks from the system's own list
                    DropdownMenuItem(text = { Text(stringResource(R.string.buses_navigate)) }, onClick = {
                        menuOpen = false
                        onDirections()
                    })
                    HorizontalDivider()
                }
                MenuTitle(stringResource(R.string.buses_openStopIn))
                AppItems(preferred) { app ->
                    menuOpen = false
                    onOpen(app)
                }
            }
        }
    }
}

/**
 * A line: its number, where it goes, who runs it, its next departures, and the star that keeps it among the rider's
 * lines. The row opens the line in the rider's transit app, asking which the first time; a long press asks again.
 * [stopName] is named under the destination for the rider's own lines, which mix stops.
 */
@Composable
private fun LineRow(
    line: BusLine,
    stopName: String?,
    isSaved: Boolean,
    preferred: TransitApp?,
    time: (Long) -> String,
    onToggle: () -> Unit,
    /** The app, and whether the rider just picked it from the menu */
    onOpen: (TransitApp, Boolean) -> Unit,
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    var menuOpen by remember { mutableStateOf(false) }
    // Where it goes; a line the rail API names no destination for is known by its operator
    val title = line.destination.ifEmpty { line.operator ?: "" }
    val company = if (line.destination.isEmpty()) null else line.operator
    val subtitle = listOfNotNull(company, stopName).filter { it.isNotEmpty() }.joinToString(" · ")
    Row(Modifier.fillMaxWidth().heightIn(min = 60.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f)) {
            Row(
                Modifier
                    .fillMaxWidth()
                    .combinedClickable(
                        onClickLabel = stringResource(R.string.buses_openLineIn, line.line),
                        onLongClick = { menuOpen = true },
                        onClick = {
                            // Straight into the rider's app; before they chose one, the menu asks
                            if (preferred != null) onOpen(preferred, false)
                            menuOpen = preferred == null
                        },
                    )
                    .padding(start = 12.dp, top = 8.dp, bottom = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                LineBadge(line.line, line.color)
                Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                    Text(
                        if (title.isEmpty()) stringResource(R.string.buses_line, line.line) else title,
                        style = skin.label(16.5f, FontWeight.Medium),
                        color = colors.text,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (subtitle.isNotEmpty()) Text(subtitle, style = skin.label(13f), color = colors.dim, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
                DepartureTimes(line.departures, time)
            }
            DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                MenuTitle(stringResource(R.string.buses_openLineIn, line.line))
                AppItems(preferred) { app ->
                    menuOpen = false
                    onOpen(app, true)
                }
            }
        }
        IconButton(onClick = onToggle) {
            val label = stringResource(if (isSaved) R.string.buses_removeLine else R.string.buses_addLine, line.line)
            if (isSaved) {
                // The favorite routes' star
                TintedIcon(Icons.Filled.Star, colors.yellow.copy(alpha = 0.75f), 24.dp, contentDescription = label)
            } else {
                TintedIcon(R.drawable.ic_star_outline, colors.dim.copy(alpha = 0.7f), 24.dp, contentDescription = label)
            }
        }
    }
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

/** The next departure, and the two after it smaller under it. */
@Composable
private fun DepartureTimes(departures: List<BusDeparture>, time: (Long) -> String) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    if (departures.isEmpty()) {
        Text(stringResource(R.string.buses_noUpcoming), style = skin.label(13f), color = colors.dim, textAlign = TextAlign.End)
        return
    }
    val next = departures[0]
    val live = stringResource(R.string.buses_live)
    Column(horizontalAlignment = Alignment.End) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            // The bus is on the road: the time follows its position
            if (next.live) Box(Modifier.size(7.dp).background(colors.success, CircleShape).semantics { contentDescription = live })
            Text(time(next.time), style = skin.label(17f, FontWeight.Bold), color = colors.text, maxLines = 1)
        }
        val later = departures.drop(1).take(2).joinToString(" · ") { time(it.time) }
        if (later.isNotEmpty()) Text(later, style = skin.label(13f), color = colors.dim, maxLines = 1)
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
 * Where the rider's lines will be, before they chose any (iOS `MyLinesSlot`): an empty line row, dashed, whose star
 * sits where the rows' stars are and fills now and then, which shows the tap better than a sentence explains it.
 */
@Composable
private fun MyLinesSlot() {
    val colors = BetterRailTheme.colors
    val outline = colors.dim.copy(alpha = 0.55f)
    var filled by remember { mutableStateOf(false) }
    // The star fills, holds and empties, every few seconds. With animations off in the system's settings the scale
    // snaps instead of springing, and the star still shows what to tap.
    LaunchedEffect(Unit) {
        while (true) {
            delay(1_500)
            filled = true
            delay(900)
            filled = false
        }
    }
    val scale by animateFloatAsState(if (filled) 1.25f else 1f, label = "myLinesStar")
    Row(
        Modifier
            .fillMaxWidth()
            .padding(bottom = 16.dp)
            .heightIn(min = 60.dp)
            .drawBehind {
                drawRoundRect(
                    outline,
                    cornerRadius = CornerRadius(12.dp.toPx()),
                    style = Stroke(1.dp.toPx(), pathEffect = PathEffect.dashPathEffect(floatArrayOf(5.dp.toPx(), 4.dp.toPx()))),
                )
            }
            .padding(start = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // A line badge's place, empty
        Box(
            Modifier
                .size(width = 46.dp, height = 26.dp)
                .drawBehind {
                    drawRoundRect(
                        outline,
                        cornerRadius = CornerRadius(6.dp.toPx()),
                        style = Stroke(1.dp.toPx(), pathEffect = PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 3.dp.toPx()))),
                    )
                },
            contentAlignment = Alignment.Center,
        ) {
            TintedIcon(R.drawable.ic_bus, colors.dim, 14.dp)
        }
        Text(
            stringResource(R.string.buses_myLinesHint),
            style = BetterRailTheme.skin.label(15f),
            color = colors.text.copy(alpha = 0.8f),
            modifier = Modifier.weight(1f).padding(horizontal = 12.dp, vertical = 8.dp),
        )
        // Where a row's star is; decoration, so it says nothing to a screen reader
        Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) {
            val star = Modifier.graphicsLayer {
                scaleX = scale
                scaleY = scale
            }
            if (filled) {
                TintedIcon(Icons.Filled.Star, colors.yellow, 24.dp, star)
            } else {
                TintedIcon(R.drawable.ic_star_outline, colors.yellow, 24.dp, star)
            }
        }
    }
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

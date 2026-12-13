package com.betterrail.ui.status

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.R
import com.betterrail.data.status.LineStatus
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.RealtimeState
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.ServiceStatusSnapshot
import com.betterrail.data.status.isDisrupted
import com.betterrail.data.telemetry.Analytics
import com.betterrail.ui.components.NavigateUpLabel
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme

/** A status screen's frame: a title bar with close or back, on the grey page colour. */
@Composable
internal fun StatusScaffold(title: String, onBack: () -> Unit, close: Boolean = false, content: @Composable (Modifier) -> Unit) {
    val colors = BetterRailTheme.colors
    val scrollBehavior = TopAppBarDefaults.pinnedScrollBehavior()
    Scaffold(
        modifier = Modifier.nestedScroll(scrollBehavior.nestedScrollConnection),
        containerColor = colors.background,
        topBar = {
            TopAppBar(
                title = { Text(title, style = BetterRailTheme.skin.heading(19f, FontWeight.Normal), maxLines = 1, overflow = TextOverflow.Ellipsis) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(
                            if (close) Icons.Filled.Close else Icons.AutoMirrored.Filled.ArrowBack,
                            contentDescription = stringResource(if (close) R.string.common_close else NavigateUpLabel),
                            tint = colors.accentText,
                        )
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.background, titleContentColor = colors.text),
                scrollBehavior = scrollBehavior,
            )
        },
    ) { padding -> content(Modifier.fillMaxSize().padding(padding)) }
}

/** A heading over a rounded card of rows, as a grouped settings list. */
@Composable
internal fun StatusSection(title: String?, content: @Composable ColumnScope.() -> Unit) {
    val colors = BetterRailTheme.colors
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (title != null) Text(title, style = BetterRailTheme.skin.label(13f, FontWeight.SemiBold), color = colors.label, modifier = Modifier.padding(horizontal = 16.dp))
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(colors.secondaryBackground), content = content)
    }
}

@Composable
internal fun RowSeparator(startPadding: androidx.compose.ui.unit.Dp = 16.dp) {
    Box(Modifier.fillMaxWidth().padding(start = startPadding).height(0.5.dp).background(BetterRailTheme.colors.separator))
}

/**
 * Every line's status, as a plain list (RN service-status-screen.tsx and line-list.tsx): a headline card for the
 * whole network, the rider's own lines first, then the disrupted ones, worst first, and one row saying the rest run
 * well. Under the rider's own lines the others fold away. Tap a line for its details.
 */
@Composable
fun ServiceStatusScreen(onClose: () -> Unit, onSelectLine: (String) -> Unit, viewModel: ServiceStatusViewModel = hiltViewModel()) {
    val state by viewModel.status.collectAsStateWithLifecycle()
    val userLineIds by viewModel.userLineIds.collectAsStateWithLifecycle()
    val texts = rememberStatusTexts(viewModel.stations, viewModel.rail)
    val haptics = rememberHaptics()
    val data = state.data
    val select = { lineId: String ->
        haptics.perform(HapticFeedbackType.ContextClick)
        Analytics.track("service_status_line_pressed", mapOf("lineId" to lineId, "source" to "list"))
        onSelectLine(lineId)
    }

    StatusScaffold(stringResource(R.string.serviceStatus_title), onClose, close = true) { modifier ->
        // A line's disruptions open on maps: their names are placed while the list is read
        RailMapWarmup(viewModel.rail, viewModel.stations)
        // A pull refreshes once the first load is in; before that the list shows its own spinner
        PullToRefreshBox(isRefreshing = data != null && state.isFetching, onRefresh = viewModel::refresh, modifier = modifier) {
            Column(
                Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(top = 12.dp, bottom = 24.dp).navigationBarsPadding(),
                verticalArrangement = Arrangement.spacedBy(24.dp),
            ) {
                when {
                    data != null -> LineList(data, userLineIds, viewModel.rail, texts, select)
                    state.error != null && !state.isFetching -> StatusError(onRetry = viewModel::refresh)
                    else -> Box(Modifier.fillMaxWidth().padding(top = 24.dp), contentAlignment = Alignment.Center) {
                        LoadingIndicator(Modifier.size(56.dp), color = BetterRailTheme.colors.dim)
                    }
                }
            }
        }
    }
}

@Composable
private fun LineList(snapshot: ServiceStatusSnapshot, userLineIds: List<String>, rail: RailLines, texts: StatusTexts, onSelectLine: (String) -> Unit) {
    val lines = snapshot.lines
    val mine = userLineIds.mapNotNull { id -> lines.firstOrNull { it.lineId == id } }
    val others = lines.filter { it.lineId !in userLineIds }
    val disrupted = others.filter { it.level.isDisrupted }.sortedByDescending { it.level.ordinal }
    // With none of the rider's lines and nothing disrupted, the headline already says every line is fine
    val showRestGood = others.any { it.level == ServiceStatusLevel.GoodService } && (disrupted.isNotEmpty() || mine.isNotEmpty())
    // Nothing runs right now (the small hours, the weekend): say so, instead of an empty list
    val nothingRunning = lines.none { it.level.isDisrupted || it.level == ServiceStatusLevel.GoodService || it.level == ServiceStatusLevel.Unknown }

    NetworkHeadline(snapshot, nothingRunning, texts)
    if (mine.isNotEmpty()) {
        StatusSection(stringResource(R.string.serviceStatus_yourLines)) {
            mine.forEachIndexed { index, line ->
                LineStatusRow(line, rail, texts, compact = line.level == ServiceStatusLevel.Unknown, last = index == mine.lastIndex) { onSelectLine(line.lineId) }
            }
        }
    }
    if (disrupted.isNotEmpty() || showRestGood) {
        if (mine.isNotEmpty()) {
            OtherLines(disrupted, showRestGood, rail, texts, onSelectLine)
        } else {
            StatusSection(stringResource(R.string.serviceStatus_allLines)) { OtherLineRows(disrupted, showRestGood, rail, texts, onSelectLine) }
        }
    }
}

@Composable
private fun OtherLineRows(disrupted: List<LineStatus>, showRestGood: Boolean, rail: RailLines, texts: StatusTexts, onSelectLine: (String) -> Unit) {
    disrupted.forEachIndexed { index, line ->
        LineStatusRow(line, rail, texts, last = !showRestGood && index == disrupted.lastIndex) { onSelectLine(line.lineId) }
    }
    if (showRestGood) RestGoodRow()
}

/** The lines other than the rider's, folded into one row that says how many are disrupted; a tap opens them. */
@Composable
private fun OtherLines(disrupted: List<LineStatus>, showRestGood: Boolean, rail: RailLines, texts: StatusTexts, onSelectLine: (String) -> Unit) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    var open by rememberSaveable { mutableStateOf(false) }
    val summary = when (disrupted.size) {
        0 -> stringResource(R.string.serviceStatus_restGood)
        1 -> stringResource(R.string.serviceStatus_disruptedLine)
        else -> stringResource(R.string.serviceStatus_disruptedLines, disrupted.size.toString())
    }
    StatusSection(null) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 50.dp).clickable(role = Role.Button) { open = !open }
                .semantics { if (open) collapse { open = false; true } else expand { open = true; true } }.padding(horizontal = 16.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Column(Modifier.weight(1f)) {
                Text(stringResource(R.string.serviceStatus_otherLines), style = skin.label(17f, FontWeight.SemiBold), color = colors.text)
                Text(summary, style = skin.label(15f), color = colors.label)
            }
            // Points to the row's trailing side while folded, and down while open
            Icon(if (open) Icons.Filled.KeyboardArrowDown else Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null, tint = colors.label)
        }
        AnimatedVisibility(open) {
            Column {
                RowSeparator(0.dp)
                OtherLineRows(disrupted, showRestGood, rail, texts, onSelectLine)
            }
        }
    }
}

/** The lines running well, summed up in one row instead of listed. */
@Composable
private fun RestGoodRow() {
    val colors = BetterRailTheme.colors
    Row(
        Modifier.fillMaxWidth().heightIn(min = 50.dp).padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(Icons.Filled.Check, contentDescription = null, tint = levelColor(ServiceStatusLevel.GoodService), modifier = Modifier.size(18.dp))
        Text(stringResource(R.string.serviceStatus_restGood), style = BetterRailTheme.skin.label(17f), color = colors.text, modifier = Modifier.weight(1f))
    }
}

/**
 * One line of the status board (RN line-status-row.tsx): the line's colour as a slim pill, its name, and its level in
 * words in the level's colour. A line whose state isn't known gets just its name, on one line.
 */
@Composable
fun LineStatusRow(status: LineStatus, rail: RailLines, texts: StatusTexts, compact: Boolean = false, last: Boolean = false, onClick: () -> Unit) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val lineColor = parseHex(rail.line(status.lineId)?.color ?: status.line.color)
    val name = texts.lineName(status)
    val label = "$name, ${texts.levelLabel(status.level)}"
    Row(
        Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick).semantics { contentDescription = label }.padding(start = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier.width(5.dp).then(if (compact) Modifier.height(22.dp) else Modifier.height(40.dp)).clip(RoundedCornerShape(2.5.dp)).background(lineColor),
        )
        Column(Modifier.weight(1f).padding(start = 12.dp)) {
            Column(Modifier.fillMaxWidth().heightIn(min = 50.dp).padding(end = 16.dp, top = 12.dp, bottom = 12.dp), verticalArrangement = Arrangement.Center) {
                if (compact) {
                    Text(name, style = skin.label(17f), color = colors.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                } else {
                    Text(name, style = skin.label(17f, FontWeight.SemiBold), color = colors.text)
                    Text(texts.lineLevels(status), style = skin.label(15f, FontWeight.Medium), color = levelInk(status.level))
                }
            }
            if (!last) RowSeparator(0.dp)
        }
    }
}

/** The whole network in a line: that all is well, how many lines are disrupted, or that nothing runs, and how live that is. */
@Composable
private fun NetworkHeadline(snapshot: ServiceStatusSnapshot, nothingRunning: Boolean, texts: StatusTexts) {
    val disruptedCount = snapshot.lines.count { it.level.isDisrupted }
    val allGood = snapshot.lines.isNotEmpty() && snapshot.lines.all { it.level == ServiceStatusLevel.GoodService || it.level == ServiceStatusLevel.NoService }
    when {
        nothingRunning -> NetworkSummary(ServiceStatusLevel.NoService, texts.levelLabel(ServiceStatusLevel.NoService), stringResource(R.string.serviceStatus_noServiceNow), snapshot.realtime)
        disruptedCount > 0 -> NetworkSummary(
            snapshot.network.level,
            if (disruptedCount == 1) stringResource(R.string.serviceStatus_disruptedLine) else stringResource(R.string.serviceStatus_disruptedLines, disruptedCount.toString()),
            null,
            snapshot.realtime,
        )
        else -> NetworkSummary(
            if (allGood) ServiceStatusLevel.GoodService else ServiceStatusLevel.Unknown,
            if (allGood) stringResource(R.string.serviceStatus_allLinesGood) else texts.levelLabel(ServiceStatusLevel.Unknown),
            null,
            snapshot.realtime,
        )
    }
}

/** The headline card: a check, an exclamation mark, or a clock in the level's colour, a few words, and how live that is. */
@Composable
private fun NetworkSummary(level: ServiceStatusLevel, title: String, detail: String?, realtime: RealtimeState) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val color = levelColor(level)
    // With no live data the title already says so; the line under it says where the numbers come from
    val source = stringResource(
        when {
            realtime.available -> R.string.serviceStatus_live
            level == ServiceStatusLevel.Unknown -> R.string.serviceStatus_fromTimetable
            else -> R.string.serviceStatus_liveUnavailable
        },
    )
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(colors.secondaryBackground).padding(16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Box(Modifier.size(48.dp).clip(CircleShape).background(color.tinted()), contentAlignment = Alignment.Center) {
            when (level) {
                ServiceStatusLevel.GoodService -> Icon(Icons.Filled.Check, contentDescription = null, tint = color, modifier = Modifier.size(24.dp))
                ServiceStatusLevel.Unknown -> Text("🕒", style = skin.label(20f))
                // Drawn, not typed: a glyph's font metrics put it off the badge's centre
                else -> Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Box(Modifier.width(4.dp).height(14.dp).clip(RoundedCornerShape(2.dp)).background(color))
                    Box(Modifier.size(4.dp).clip(CircleShape).background(color))
                }
            }
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = skin.label(20f, FontWeight.Bold), color = colors.text)
            detail?.let { Text(it, style = skin.label(15f), color = colors.text) }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.padding(top = 2.dp)) {
                if (realtime.available) Box(Modifier.size(8.dp).clip(CircleShape).background(levelColor(ServiceStatusLevel.GoodService)))
                Text(source, style = skin.label(13f), color = colors.label)
            }
        }
    }
}

package com.betterrail.ui.status

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.WindowInsets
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
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.ScaffoldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.R
import com.betterrail.data.status.LineStatus
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.ServiceStatusSnapshot
import com.betterrail.data.status.isDisrupted
import com.betterrail.data.status.overallLevel
import com.betterrail.data.status.runningLines
import com.betterrail.data.telemetry.Analytics
import com.betterrail.notifications.Channels
import com.betterrail.ui.components.NavigateUpLabel
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import java.io.IOException
import kotlinx.coroutines.delay

/**
 * A status screen's Material 3 frame: a pinned TopAppBar with a standard M3 back or close control, on the surface
 * canvas or on the sheet over the status map.
 */
@Composable
internal fun StatusScaffold(
    title: String,
    onBack: () -> Unit,
    close: Boolean = false,
    actions: @Composable RowScope.() -> Unit = {},
    subtitle: StatusSubtitle? = null,
    content: @Composable (Modifier) -> Unit,
) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val scrollBehavior = TopAppBarDefaults.pinnedScrollBehavior()
    // On the sheet over the map, the bar is the sheet's own top
    val overMap = LocalStatusOverMap.current
    val barInsets = if (overMap) WindowInsets(0) else TopAppBarDefaults.windowInsets
    val navIcon: @Composable () -> Unit = {
        IconButton(onClick = onBack) {
            Icon(
                if (close) Icons.Filled.Close else Icons.AutoMirrored.Filled.ArrowBack,
                contentDescription = stringResource(if (close) R.string.common_close else NavigateUpLabel),
                tint = scheme.onSurface,
            )
        }
    }
    val topBarColors = TopAppBarDefaults.topAppBarColors(
        containerColor = scheme.surface,
        scrolledContainerColor = if (overMap) scheme.surface else scheme.surfaceContainer,
        navigationIconContentColor = scheme.onSurface,
        titleContentColor = scheme.onSurface,
        actionIconContentColor = scheme.onSurfaceVariant,
    )

    Scaffold(
        modifier = Modifier.nestedScroll(scrollBehavior.nestedScrollConnection),
        containerColor = scheme.surface,
        // The sheet runs under the navigation bar, and its pages end clear of it
        contentWindowInsets = if (overMap) WindowInsets(0) else ScaffoldDefaults.contentWindowInsets,
        topBar = {
            CenterAlignedTopAppBar(
                windowInsets = barInsets,
                title = {
                    Column(Modifier.semantics(mergeDescendants = true) { heading() }, horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(
                            title,
                            style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold, fontSize = 18.sp).withSkin(skin.headingFont),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (subtitle != null) SubtitleText(subtitle)
                    }
                },
                navigationIcon = navIcon,
                actions = actions,
                colors = topBarColors,
                scrollBehavior = scrollBehavior,
            )
        },
    ) { padding -> content(Modifier.fillMaxSize().padding(padding)) }
}

/** How the network or a line is running, under the page's title; [short] in place of a [text] the bar has no room for. */
internal data class StatusSubtitle(val level: ServiceStatusLevel, val text: String, val short: String? = null)

@Composable
private fun SubtitleText(subtitle: StatusSubtitle) {
    var fits by remember(subtitle) { mutableStateOf(true) }
    Text(
        if (fits) subtitle.text else subtitle.short ?: subtitle.text,
        style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium).withSkin(BetterRailTheme.skin.labelFont),
        color = levelInk(subtitle.level),
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        onTextLayout = { if (it.hasVisualOverflow) fits = false },
        modifier = Modifier.semantics { contentDescription = subtitle.text },
    )
}

/** A section's heading, with a quiet word on what's in it at the other edge, or under it where they don't both fit. */
@Composable
internal fun StatusHeading(title: String, detail: String? = null) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    FlowRow(
        Modifier.fillMaxWidth().padding(horizontal = 4.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        itemVerticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            title,
            style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
            color = scheme.onSurfaceVariant,
            modifier = Modifier.padding(end = 12.dp).semantics { heading() },
        )
        if (detail != null) {
            Text(detail, style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont), color = scheme.onSurfaceVariant)
        }
    }
}

/** A Material 3 section heading over an expressive segmented group of rows. */
@Composable
internal fun StatusSection(title: String, detail: String? = null, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        StatusHeading(title, detail)
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(2.dp), content = content)
    }
}

@Composable
internal fun RowSeparator(startPadding: Dp = 16.dp) {
    HorizontalDivider(
        modifier = Modifier.padding(start = startPadding),
        thickness = 0.5.dp,
        color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f),
    )
}

/**
 * Every line's status (RN service-status-screen.tsx and line-list.tsx): a headline card for the whole network,
 * the rider's own lines first, then the disrupted ones, worst first, and one row saying the rest run well. Under the
 * rider's own lines the others fold away, and opening the fold names every one of them. Tap a line for its details.
 * Beside the lines, what Israel Railways announced ([ServiceUpdatesList]), of which one can be open, [openUpdateId]: the
 * map shows that one.
 */
@Composable
fun ServiceStatusScreen(
    onClose: () -> Unit,
    onSelectLine: (String) -> Unit,
    onOpenNotifications: () -> Unit,
    openUpdateId: String?,
    onOpenUpdate: (String?) -> Unit,
    viewModel: ServiceStatusViewModel = hiltViewModel(),
    notificationsViewModel: NotificationsViewModel = hiltViewModel(),
) {
    val rail by viewModel.rail.collectAsStateWithLifecycle()
    val state by viewModel.status.collectAsStateWithLifecycle()
    val userLineIds by viewModel.userLineIds.collectAsStateWithLifecycle()
    val settings by notificationsViewModel.settings.collectAsStateWithLifecycle()
    val alertsPermission = rememberPushPermission(Channels.STATION_ALERTS)
    val followedCount = settings?.stationAlerts.orEmpty().count { viewModel.stations[it.stationId] != null }
    val alertsPaused = followedCount > 0 && alertsPermission.granted == false
    val alertsActive = followedCount > 0 && !alertsPaused
    val texts = rememberStatusTexts(viewModel.stations, rail)
    val haptics = rememberHaptics()
    val data = state.data
    var tab by rememberSaveable { mutableStateOf(StatusTab.Lines) }
    // Taken down while it was open: it must not open by itself if it comes back
    LaunchedEffect(data, openUpdateId) {
        val updates = data?.updates
        if (openUpdateId != null && updates != null && updates.none { it.id == openUpdateId }) onOpenUpdate(null)
    }
    val select = { lineId: String ->
        haptics.perform(HapticFeedbackType.ContextClick)
        Analytics.track("service_status_line_pressed", mapOf("lineId" to lineId, "source" to "list"))
        onSelectLine(lineId)
    }
    // iOS tells a missing connection apart from a failed request; a network failure is the app's sign of the former
    val offline = state.error is IOException
    val bellDescription = when {
        alertsPaused -> "${stringResource(R.string.stationAlerts_settingsTitle)}, ${stringResource(R.string.stationAlerts_statusPaused)}"
        followedCount > 0 -> "${stringResource(R.string.stationAlerts_settingsTitle)}, ${pluralStringResource(R.plurals.stationAlerts_stationCount, followedCount, followedCount)}"
        else -> stringResource(R.string.stationAlerts_settingsTitle)
    }

    StatusScaffold(
        stringResource(R.string.serviceStatus_title),
        onClose,
        close = true,
        subtitle = data?.let { networkSubtitle(it, texts) },
        // As on iOS, the bell opens the station alerts hub and reflects active or paused state
        actions = {
            IconButton(onClick = {
                Analytics.track("station_alerts_settings_pressed", mapOf("source" to "service_status"))
                onOpenNotifications()
            }) {
                when {
                    alertsPaused -> TintedIcon(R.drawable.symbol_notifications_off, BetterRailTheme.colors.destroy, 22.dp, Modifier.semantics { contentDescription = bellDescription })
                    alertsActive -> Icon(
                        Icons.Filled.Notifications,
                        contentDescription = bellDescription,
                        tint = MaterialTheme.colorScheme.primary,
                    )
                    else -> Icon(
                        Icons.Outlined.Notifications,
                        contentDescription = bellDescription,
                        tint = MaterialTheme.colorScheme.onSurface,
                    )
                }
            }
        },
    ) { modifier ->
        // A train opens on a map of its line: its names are placed while the list is read
        RailMapWarmup(rail, viewModel.stations)
        Column(
            modifier
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(top = 8.dp, bottom = 28.dp)
                .then(if (data == null || LocalStatusOverMap.current) Modifier.navigationBarsPadding() else Modifier),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            when {
                data != null -> {
                    val updates = data.updates
                    // Missing from an older server
                    if (updates != null) StatusTabPicker(tab) {
                        tab = it
                        // Its page is the map's too, which goes back to the lines
                        if (it == StatusTab.Lines) onOpenUpdate(null)
                    }
                    if (updates != null && tab == StatusTab.Updates) {
                        ServiceUpdatesList(updates, openUpdateId, rail, texts, onOpenUpdate)
                    } else {
                        updates.orEmpty().filter { it.prominent }.forEach { update ->
                            ProminentUpdateCard(update, texts) {
                                onOpenUpdate(update.id)
                                tab = StatusTab.Updates
                            }
                        }
                        LineList(data, state.dataUpdatedAt, userLineIds, rail, texts, select)
                    }
                }
                state.error != null && !state.isFetching && offline -> NoInternet()
                state.error != null && !state.isFetching -> StatusError(onRetry = viewModel::refresh)
                else -> Box(Modifier.fillMaxWidth().padding(top = 48.dp), contentAlignment = Alignment.Center) {
                    LoadingIndicator(Modifier.size(56.dp), color = MaterialTheme.colorScheme.primary)
                }
            }
        }
    }
}

/** "Updated just now", "Updated 2 min ago", "Updated 1 hr ago", ticking over as each minute since the fetch passes (iOS NetworkHeadline). */
@Composable
private fun updatedAgo(updatedAt: Long): String {
    val now by produceState(System.currentTimeMillis(), updatedAt) {
        while (true) {
            value = System.currentTimeMillis()
            delay(60_000 - (value - updatedAt).mod(60_000L))
        }
    }
    val minutes = ((now - updatedAt) / 60_000).coerceAtLeast(0).toInt()
    return when {
        minutes == 0 -> stringResource(R.string.serviceStatus_updatedJustNow)
        minutes < 60 -> pluralStringResource(R.plurals.serviceStatus_updatedMinutesAgo, minutes, minutes.toString())
        else -> pluralStringResource(R.plurals.serviceStatus_updatedHoursAgo, minutes / 60, (minutes / 60).toString())
    }
}

/** No connection (iOS RouteListError's no-internet state): a crossed-out wifi and the route list's words. */
@Composable
private fun NoInternet() {
    val colors = BetterRailTheme.colors
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(top = 32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        TintedIcon(R.drawable.symbol_wifi_off, colors.dim.copy(alpha = 0.75f), 45.dp, Modifier.padding(bottom = 16.dp))
        Text(
            stringResource(R.string.routes_noInternetConnection),
            style = MaterialTheme.typography.bodyLarge.withSkin(BetterRailTheme.skin.labelFont),
            color = MaterialTheme.colorScheme.onSurface,
            textAlign = TextAlign.Center,
        )
    }
}

@Composable
private fun LineList(snapshot: ServiceStatusSnapshot, updatedAt: Long, userLineIds: List<String>, rail: RailLines, texts: StatusTexts, onSelectLine: (String) -> Unit) {
    // Only what runs around now: a line with no trains on the timetable in force has nothing to say
    val lines = snapshot.runningLines
    val mine = userLineIds.mapNotNull { id -> lines.firstOrNull { it.lineId == id } }
    val others = lines.filter { it.lineId !in userLineIds }
    val disrupted = others.filter { it.level.isDisrupted }.sortedByDescending { it.level.ordinal }
    val freshness = freshness(snapshot, updatedAt)

    if (mine.isNotEmpty()) {
        StatusSection(stringResource(R.string.serviceStatus_yourLines), freshness) {
            // A line whose state isn't known has nothing to say here: the headline says why
            LineRows(mine, startIndex = 0, totalCount = mine.size, compactUnknown = true, rail = rail, texts = texts, onSelectLine = onSelectLine)
        }
        if (others.isNotEmpty()) OtherLines(disrupted + others.filterNot { it.level.isDisrupted }, rail, texts, onSelectLine)
    } else if (disrupted.isNotEmpty()) {
        val showRestGood = others.any { it.level == ServiceStatusLevel.GoodService }
        val total = disrupted.size + if (showRestGood) 1 else 0
        StatusSection(stringResource(R.string.serviceStatus_allLines), freshness) {
            LineRows(disrupted, startIndex = 0, totalCount = total, rail = rail, texts = texts, onSelectLine = onSelectLine)
            if (showRestGood) RestGoodRow(shape = statusGroupedItemShape(total - 1, total))
        }
    } else if (lines.isEmpty()) {
        // Nothing runs right now (the small hours, the weekend): say so, instead of an empty list
        Text(
            stringResource(R.string.serviceStatus_noServiceNow),
            style = MaterialTheme.typography.bodyLarge.withSkin(BetterRailTheme.skin.labelFont),
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth().padding(top = 16.dp),
        )
    } else {
        // The bar says how every line is running; the page is for the lines themselves
        StatusSection(stringResource(R.string.serviceStatus_allLines), freshness) {
            LineRows(lines, startIndex = 0, totalCount = lines.size, compactUnknown = true, rail = rail, texts = texts, onSelectLine = onSelectLine)
        }
    }
}

/**
 * A row for each line, in a card of [totalCount] rows where they start at [startIndex]. [compactUnknown] leaves a line
 * whose state isn't known with its name alone.
 */
@Composable
private fun LineRows(
    lines: List<LineStatus>,
    startIndex: Int,
    totalCount: Int,
    rail: RailLines,
    texts: StatusTexts,
    compactUnknown: Boolean = false,
    onSelectLine: (String) -> Unit,
) {
    lines.forEachIndexed { index, line ->
        LineStatusRow(
            status = line,
            rail = rail,
            texts = texts,
            compact = compactUnknown && line.level == ServiceStatusLevel.Unknown,
            shape = statusGroupedItemShape(startIndex + index, totalCount),
            onClick = { onSelectLine(line.lineId) },
        )
    }
}

/** The lines other than the rider's, folded into one row that says how they are running; a tap opens all of them. */
@Composable
private fun OtherLines(lines: List<LineStatus>, rail: RailLines, texts: StatusTexts, onSelectLine: (String) -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    var open by rememberSaveable { mutableStateOf(false) }
    val disruptedCount = lines.count { it.level.isDisrupted }
    val level = lines.overallLevel()
    val summary = when {
        disruptedCount == 1 -> stringResource(R.string.serviceStatus_disruptedLine)
        disruptedCount > 1 -> stringResource(R.string.serviceStatus_disruptedLines, disruptedCount.toString())
        level == ServiceStatusLevel.GoodService -> stringResource(R.string.serviceStatus_restGood)
        else -> texts.levelLabel(level)
    }
    val bottomRadius by animateDpAsState(
        targetValue = if (open) StatusGroupInnerRadius else StatusGroupOuterRadius,
        label = "otherLinesCorner",
    )
    val chevronRotation by animateFloatAsState(
        targetValue = if (open) 180f else 0f,
        label = "otherLinesChevron",
    )
    val headerShape = RoundedCornerShape(
        topStart = StatusGroupOuterRadius,
        topEnd = StatusGroupOuterRadius,
        bottomStart = bottomRadius,
        bottomEnd = bottomRadius,
    )

    Column(Modifier.fillMaxWidth().animateContentSize(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Surface(
            onClick = { open = !open },
            shape = headerShape,
            color = statusCardContainer(),
            modifier = Modifier
                .fillMaxWidth()
                .ignoreSlides()
                .semantics(mergeDescendants = true) {
                    role = Role.Button
                    if (open) collapse { open = false; true } else expand { open = true; true }
                },
        ) {
            ListItem(
                colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                headlineContent = {
                    Text(
                        stringResource(R.string.serviceStatus_otherLines),
                        style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                        color = scheme.onSurface,
                    )
                },
                supportingContent = {
                    Text(
                        summary,
                        style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                        color = scheme.onSurfaceVariant,
                    )
                },
                trailingContent = {
                    Box(
                        Modifier.size(32.dp).clip(CircleShape).background(statusPillContainer()),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            Icons.Filled.KeyboardArrowDown,
                            contentDescription = null,
                            tint = scheme.onSurfaceVariant,
                            modifier = Modifier.size(20.dp).graphicsLayer { rotationZ = chevronRotation },
                        )
                    }
                },
            )
        }
        AnimatedVisibility(
            visible = open,
            enter = expandVertically() + fadeIn(),
            exit = shrinkVertically() + fadeOut(),
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                LineRows(lines, startIndex = 1, totalCount = 1 + lines.size, rail = rail, texts = texts, onSelectLine = onSelectLine)
            }
        }
    }
}

/** The lines running well, summed up in one row instead of listed. */
@Composable
private fun RestGoodRow(shape: Shape = StatusCardShape) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val goodColor = levelColor(ServiceStatusLevel.GoodService)
    Surface(
        shape = shape,
        color = statusCardContainer(),
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
    ) {
        ListItem(
            colors = ListItemDefaults.colors(containerColor = Color.Transparent),
            leadingContent = {
                Box(
                    Modifier.size(28.dp).clip(CircleShape).background(goodColor.tinted(0.16f)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Filled.Check, contentDescription = null, tint = goodColor, modifier = Modifier.size(16.dp))
                }
            },
            headlineContent = {
                Text(
                    stringResource(R.string.serviceStatus_restGood),
                    style = MaterialTheme.typography.bodyLarge.withSkin(skin.labelFont),
                    color = scheme.onSurfaceVariant,
                )
            },
        )
    }
}

/**
 * One line of the status board (RN line-status-row.tsx): the line's colour as a slim pill, its name, and its level in
 * words in the level's colour. A line whose state isn't known gets just its name, on one line.
 */
@Composable
fun LineStatusRow(
    status: LineStatus,
    rail: RailLines,
    texts: StatusTexts,
    compact: Boolean = false,
    shape: Shape = StatusCardShape,
    onClick: () -> Unit,
) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val lineColor = parseHex(rail.line(status.lineId)?.color ?: status.line.color)
    val name = texts.lineName(status)
    val label = "$name, ${texts.lineLevels(status)}"
    Surface(
        onClick = onClick,
        shape = shape,
        color = statusCardContainer(),
        modifier = Modifier
            .fillMaxWidth()
            .ignoreSlides()
            .semantics(mergeDescendants = true) {
                role = Role.Button
                contentDescription = label
            },
    ) {
        ListItem(
            modifier = Modifier.heightIn(min = if (compact) 56.dp else 68.dp),
            colors = ListItemDefaults.colors(containerColor = Color.Transparent),
            leadingContent = {
                Box(
                    Modifier
                        .width(6.dp)
                        .height(if (compact) 24.dp else 38.dp)
                        .clip(CircleShape)
                        .background(lineColor),
                )
            },
            headlineContent = {
                Text(
                    name,
                    style = MaterialTheme.typography.titleMedium.copy(
                        fontWeight = if (compact) FontWeight.Normal else FontWeight.SemiBold,
                    ).withSkin(skin.labelFont),
                    color = scheme.onSurface,
                    maxLines = if (compact) 1 else 2,
                    overflow = TextOverflow.Ellipsis,
                )
            },
            supportingContent = if (compact) {
                null
            } else {
                {
                    Text(
                        texts.lineLevels(status),
                        style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                        color = levelInk(status.level),
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(top = 2.dp),
                    )
                }
            },
        )
    }
}

/** The whole network's level: nothing runs, the worst disruption, all is well, or not known. */
private fun networkLevel(snapshot: ServiceStatusSnapshot): ServiceStatusLevel = when {
    snapshot.runningLines.isEmpty() -> ServiceStatusLevel.NoService
    snapshot.lines.any { it.level.isDisrupted } -> snapshot.network.level
    snapshot.runningLines.all { it.level == ServiceStatusLevel.GoodService } -> ServiceStatusLevel.GoodService
    else -> ServiceStatusLevel.Unknown
}

/** The whole network in a line: that all is well, how many lines are disrupted, or that nothing runs. */
@Composable
private fun networkSubtitle(snapshot: ServiceStatusSnapshot, texts: StatusTexts): StatusSubtitle {
    val level = networkLevel(snapshot)
    val disruptedCount = snapshot.lines.count { it.level.isDisrupted }
    return StatusSubtitle(
        level,
        when {
            level == ServiceStatusLevel.GoodService -> stringResource(R.string.serviceStatus_allLinesGood)
            disruptedCount == 0 -> texts.levelLabel(level)
            disruptedCount == 1 -> stringResource(R.string.serviceStatus_disruptedLine)
            else -> stringResource(R.string.serviceStatus_disruptedLines, disruptedCount.toString())
        },
    )
}

/** When the live snapshot was fetched; with no live data, where the numbers come from. */
@Composable
private fun freshness(snapshot: ServiceStatusSnapshot, updatedAt: Long): String {
    val realtime = snapshot.realtime.available
    return when {
        realtime && updatedAt > 0 -> updatedAgo(updatedAt)
        realtime -> stringResource(R.string.serviceStatus_live)
        networkLevel(snapshot) == ServiceStatusLevel.Unknown -> stringResource(R.string.serviceStatus_fromTimetable)
        else -> stringResource(R.string.serviceStatus_liveUnavailable)
    }
}

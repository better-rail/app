package com.betterrail.ui.status

import android.icu.text.RelativeDateTimeFormatter
import android.icu.util.ULocale
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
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
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MediumTopAppBar
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.pulltorefresh.PullToRefreshDefaults
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import com.betterrail.notifications.Channels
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
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import kotlinx.coroutines.delay
import java.io.IOException
import java.util.Locale

/**
 * A status screen's Material 3 frame: a pinned or collapsing Medium TopAppBar with a proper M3 back or tonal close
 * control, on the surface canvas.
 */
@Composable
internal fun StatusScaffold(
    title: String,
    onBack: () -> Unit,
    close: Boolean = false,
    collapsing: Boolean = false,
    actions: @Composable RowScope.() -> Unit = {},
    titleContent: (@Composable () -> Unit)? = null,
    content: @Composable (Modifier) -> Unit,
) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val scrollBehavior = if (collapsing) {
        TopAppBarDefaults.exitUntilCollapsedScrollBehavior()
    } else {
        TopAppBarDefaults.pinnedScrollBehavior()
    }
    val navIcon: @Composable () -> Unit = {
        if (close) {
            FilledTonalIconButton(
                onClick = onBack,
                modifier = Modifier.padding(start = 4.dp).size(48.dp),
                colors = IconButtonDefaults.filledTonalIconButtonColors(
                    containerColor = scheme.surfaceContainerHighest,
                    contentColor = scheme.onSurface,
                ),
            ) {
                Icon(
                    Icons.Filled.Close,
                    contentDescription = stringResource(R.string.common_close),
                    modifier = Modifier.size(20.dp),
                )
            }
        } else {
            IconButton(onClick = onBack, modifier = Modifier.size(48.dp)) {
                Icon(
                    Icons.AutoMirrored.Filled.ArrowBack,
                    contentDescription = stringResource(NavigateUpLabel),
                    tint = scheme.onSurface,
                )
            }
        }
    }
    val topBarColors = TopAppBarDefaults.topAppBarColors(
        containerColor = scheme.surface,
        scrolledContainerColor = scheme.surfaceContainer,
        navigationIconContentColor = scheme.onSurface,
        titleContentColor = scheme.onSurface,
        actionIconContentColor = scheme.onSurfaceVariant,
    )

    Scaffold(
        modifier = Modifier.nestedScroll(scrollBehavior.nestedScrollConnection),
        containerColor = scheme.surface,
        topBar = {
            if (collapsing) {
                MediumTopAppBar(
                    title = titleContent ?: {
                        Text(
                            title,
                            style = MaterialTheme.typography.headlineSmall.withSkin(skin.headingFont),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    },
                    navigationIcon = navIcon,
                    actions = actions,
                    colors = topBarColors,
                    scrollBehavior = scrollBehavior,
                )
            } else {
                TopAppBar(
                    title = titleContent ?: {
                        Text(
                            title,
                            style = MaterialTheme.typography.titleLarge.withSkin(skin.headingFont),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    },
                    navigationIcon = navIcon,
                    actions = actions,
                    colors = topBarColors,
                    scrollBehavior = scrollBehavior,
                )
            }
        },
    ) { padding -> content(Modifier.fillMaxSize().padding(padding)) }
}

/** A Material 3 section heading over an expressive segmented group of rows. */
@Composable
internal fun StatusSection(title: String?, content: @Composable ColumnScope.() -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (title != null) {
            Text(
                title,
                style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
                color = scheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 4.dp).semantics { heading() },
            )
        }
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
 * rider's own lines the others fold away. Tap a line for its details.
 */
@Composable
fun ServiceStatusScreen(
    onClose: () -> Unit,
    onSelectLine: (String) -> Unit,
    onOpenNotifications: () -> Unit,
    viewModel: ServiceStatusViewModel = hiltViewModel(),
    notificationsViewModel: NotificationsViewModel = hiltViewModel(),
) {
    val state by viewModel.status.collectAsStateWithLifecycle()
    val userLineIds by viewModel.userLineIds.collectAsStateWithLifecycle()
    val settings by notificationsViewModel.settings.collectAsStateWithLifecycle()
    val alertsPermission = rememberPushPermission(Channels.STATION_ALERTS)
    val followedCount = settings?.stationAlerts.orEmpty().count { viewModel.stations[it.stationId] != null }
    val alertsPaused = followedCount > 0 && alertsPermission.granted == false
    val alertsActive = followedCount > 0 && !alertsPaused
    val texts = rememberStatusTexts(viewModel.stations, viewModel.rail)
    val haptics = rememberHaptics()
    val data = state.data
    val select = { lineId: String ->
        haptics.perform(HapticFeedbackType.ContextClick)
        Analytics.track("service_status_line_pressed", mapOf("lineId" to lineId, "source" to "list"))
        onSelectLine(lineId)
    }
    val pullState = rememberPullToRefreshState()
    val refreshing = data != null && state.isFetching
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
        collapsing = true,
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
        // A line's disruptions open on maps: their names are placed while the list is read
        RailMapWarmup(viewModel.rail, viewModel.stations)
        Column(modifier) {
            // A pull refreshes once the first load is in; before that the list shows its own spinner
            PullToRefreshBox(
                isRefreshing = refreshing,
                onRefresh = viewModel::refresh,
                state = pullState,
                indicator = {
                    PullToRefreshDefaults.LoadingIndicator(
                        state = pullState,
                        isRefreshing = refreshing,
                        modifier = Modifier.align(Alignment.TopCenter),
                    )
                },
                modifier = Modifier.weight(1f).fillMaxWidth(),
            ) {
                Column(
                    Modifier
                        .fillMaxSize()
                        .verticalScroll(rememberScrollState())
                        .padding(horizontal = 16.dp)
                        .padding(top = 8.dp, bottom = 28.dp)
                        .then(if (data == null) Modifier.navigationBarsPadding() else Modifier),
                    verticalArrangement = Arrangement.spacedBy(20.dp),
                ) {
                    when {
                        data != null -> LineList(data, userLineIds, viewModel.rail, texts, select)
                        state.error != null && !state.isFetching && offline -> NoInternet()
                        state.error != null && !state.isFetching -> StatusError(onRetry = viewModel::refresh)
                        else -> Box(Modifier.fillMaxWidth().padding(top = 48.dp), contentAlignment = Alignment.Center) {
                            LoadingIndicator(Modifier.size(56.dp), color = MaterialTheme.colorScheme.primary)
                        }
                    }
                }
            }
            if (data != null && state.dataUpdatedAt > 0) LastUpdated(state.dataUpdatedAt, texts)
        }
    }
}

/** "Updated 5 minutes ago" under the list, ticking over every half minute (iOS LastUpdatedLabel). */
@Composable
private fun LastUpdated(updatedAt: Long, texts: StatusTexts) {
    val now by produceState(System.currentTimeMillis(), updatedAt) {
        while (true) {
            value = System.currentTimeMillis()
            delay(30_000)
        }
    }
    val minutes = ((now - updatedAt) / 60_000).coerceAtLeast(0)
    val text = if (minutes == 0L) {
        stringResource(R.string.serviceStatus_updatedJustNow)
    } else {
        stringResource(R.string.serviceStatus_lastUpdated, minutesAgo(minutes, Locale.forLanguageTag(texts.language.code)))
    }
    Text(
        text,
        style = MaterialTheme.typography.bodySmall.withSkin(BetterRailTheme.skin.labelFont),
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        textAlign = TextAlign.Center,
        modifier = Modifier.fillMaxWidth().navigationBarsPadding().padding(vertical = 8.dp),
    )
}

/** "5 minutes ago", "2 hours ago", "3 days ago" in the app's language, as iOS's relative date formatter says it */
private fun minutesAgo(minutes: Long, locale: Locale): String {
    val formatter = RelativeDateTimeFormatter.getInstance(ULocale.forLocale(locale))
    return when {
        minutes < 60 -> formatter.format(minutes.toDouble(), RelativeDateTimeFormatter.Direction.LAST, RelativeDateTimeFormatter.RelativeUnit.MINUTES)
        minutes < 24 * 60 -> formatter.format((minutes / 60).toDouble(), RelativeDateTimeFormatter.Direction.LAST, RelativeDateTimeFormatter.RelativeUnit.HOURS)
        else -> formatter.format((minutes / (24 * 60)).toDouble(), RelativeDateTimeFormatter.Direction.LAST, RelativeDateTimeFormatter.RelativeUnit.DAYS)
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
                LineStatusRow(
                    status = line,
                    rail = rail,
                    texts = texts,
                    compact = line.level == ServiceStatusLevel.Unknown,
                    last = index == mine.lastIndex,
                    shape = statusGroupedItemShape(index, mine.size),
                    onClick = { onSelectLine(line.lineId) },
                )
            }
        }
    }
    if (disrupted.isNotEmpty() || showRestGood) {
        if (mine.isNotEmpty()) {
            OtherLines(disrupted, showRestGood, rail, texts, onSelectLine)
        } else {
            val total = disrupted.size + if (showRestGood) 1 else 0
            StatusSection(stringResource(R.string.serviceStatus_allLines)) {
                OtherLineRows(disrupted, showRestGood, startIndex = 0, totalCount = total, rail = rail, texts = texts, onSelectLine = onSelectLine)
            }
        }
    }
}

@Composable
private fun OtherLineRows(
    disrupted: List<LineStatus>,
    showRestGood: Boolean,
    startIndex: Int,
    totalCount: Int,
    rail: RailLines,
    texts: StatusTexts,
    onSelectLine: (String) -> Unit,
) {
    disrupted.forEachIndexed { index, line ->
        LineStatusRow(
            status = line,
            rail = rail,
            texts = texts,
            last = !showRestGood && index == disrupted.lastIndex,
            shape = statusGroupedItemShape(startIndex + index, totalCount),
            onClick = { onSelectLine(line.lineId) },
        )
    }
    if (showRestGood) RestGoodRow(shape = statusGroupedItemShape(totalCount - 1, totalCount))
}

/** The lines other than the rider's, folded into one row that says how many are disrupted; a tap opens them. */
@Composable
private fun OtherLines(disrupted: List<LineStatus>, showRestGood: Boolean, rail: RailLines, texts: StatusTexts, onSelectLine: (String) -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    var open by rememberSaveable { mutableStateOf(false) }
    val summary = when (disrupted.size) {
        0 -> stringResource(R.string.serviceStatus_restGood)
        1 -> stringResource(R.string.serviceStatus_disruptedLine)
        else -> stringResource(R.string.serviceStatus_disruptedLines, disrupted.size.toString())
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
    val totalCount = 1 + disrupted.size + if (showRestGood) 1 else 0

    Column(Modifier.fillMaxWidth().animateContentSize(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Surface(
            onClick = { open = !open },
            shape = headerShape,
            color = statusCardContainer(),
            modifier = Modifier
                .fillMaxWidth()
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
                OtherLineRows(disrupted, showRestGood, startIndex = 1, totalCount = totalCount, rail = rail, texts = texts, onSelectLine = onSelectLine)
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
    last: Boolean = false,
    shape: Shape = StatusCardShape,
    onClick: () -> Unit,
) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val lineColor = parseHex(rail.line(status.lineId)?.color ?: status.line.color)
    val name = texts.lineName(status)
    val label = "$name, ${texts.levelLabel(status.level)}"
    Surface(
        onClick = onClick,
        shape = shape,
        color = statusCardContainer(),
        modifier = Modifier
            .fillMaxWidth()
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

private data class HeadlineState(val level: ServiceStatusLevel, val title: String, val detail: String?, val realtime: RealtimeState)

/** The whole network in a line: that all is well, how many lines are disrupted, or that nothing runs, and how live that is. */
@Composable
private fun NetworkHeadline(snapshot: ServiceStatusSnapshot, nothingRunning: Boolean, texts: StatusTexts) {
    val disruptedCount = snapshot.lines.count { it.level.isDisrupted }
    val allGood = snapshot.lines.isNotEmpty() && snapshot.lines.all { it.level == ServiceStatusLevel.GoodService || it.level == ServiceStatusLevel.NoService }
    val model = when {
        nothingRunning -> HeadlineState(
            ServiceStatusLevel.NoService,
            texts.levelLabel(ServiceStatusLevel.NoService),
            stringResource(R.string.serviceStatus_noServiceNow),
            snapshot.realtime,
        )
        disruptedCount > 0 -> HeadlineState(
            snapshot.network.level,
            if (disruptedCount == 1) stringResource(R.string.serviceStatus_disruptedLine) else stringResource(R.string.serviceStatus_disruptedLines, disruptedCount.toString()),
            null,
            snapshot.realtime,
        )
        else -> HeadlineState(
            if (allGood) ServiceStatusLevel.GoodService else ServiceStatusLevel.Unknown,
            if (allGood) stringResource(R.string.serviceStatus_allLinesGood) else texts.levelLabel(ServiceStatusLevel.Unknown),
            null,
            snapshot.realtime,
        )
    }
    AnimatedContent(
        targetState = model,
        transitionSpec = { fadeIn(tween(220)) togetherWith fadeOut(tween(180)) },
        label = "networkHeadline",
    ) { current ->
        NetworkSummary(current.level, current.title, current.detail, current.realtime)
    }
}

/** The headline card: a check, an exclamation mark, or a clock in the level's colour, a few words, and how live that is. */
@Composable
private fun NetworkSummary(level: ServiceStatusLevel, title: String, detail: String?, realtime: RealtimeState) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val dark = BetterRailTheme.colors.isDark
    val color = levelColor(level)
    // With no live data the title already says so; the line under it says where the numbers come from
    val source = stringResource(
        when {
            realtime.available -> R.string.serviceStatus_live
            level == ServiceStatusLevel.Unknown -> R.string.serviceStatus_fromTimetable
            else -> R.string.serviceStatus_liveUnavailable
        },
    )
    Card(
        shape = StatusHeroShape,
        colors = CardDefaults.cardColors(containerColor = statusCardContainer()),
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
    ) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 18.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Box(
                Modifier
                    .size(52.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(color.tinted(if (dark) 0.22f else 0.15f)),
                contentAlignment = Alignment.Center,
            ) {
                when (level) {
                    ServiceStatusLevel.GoodService -> Icon(
                        Icons.Filled.Check,
                        contentDescription = null,
                        tint = color,
                        modifier = Modifier.size(26.dp),
                    )
                    ServiceStatusLevel.Unknown -> ClockGlyph(color, Modifier.size(24.dp))
                    // Drawn, not typed: a glyph's font metrics put it off the badge's centre
                    else -> Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(3.5.dp)) {
                        Box(Modifier.width(4.dp).height(15.dp).clip(CircleShape).background(color))
                        Box(Modifier.size(4.5.dp).clip(CircleShape).background(color))
                    }
                }
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    title,
                    style = MaterialTheme.typography.titleLarge.withSkin(skin.headingFont),
                    color = scheme.onSurface,
                )
                detail?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                        color = scheme.onSurfaceVariant,
                    )
                }
                if (realtime.available) {
                    val liveColor = levelColor(ServiceStatusLevel.GoodService)
                    val pulse = rememberInfiniteTransition(label = "livePulse")
                    val dotAlpha by pulse.animateFloat(
                        initialValue = 1f,
                        targetValue = 0.45f,
                        animationSpec = infiniteRepeatable(tween(1300), RepeatMode.Reverse),
                        label = "liveDotAlpha",
                    )
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        modifier = Modifier
                            .padding(top = 2.dp)
                            .clip(CircleShape)
                            .background(liveColor.tinted(if (dark) 0.18f else 0.13f))
                            .padding(horizontal = 10.dp, vertical = 4.dp),
                    ) {
                        Box(Modifier.size(7.dp).alpha(dotAlpha).clip(CircleShape).background(liveColor))
                        Text(
                            source,
                            style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                            color = levelInk(ServiceStatusLevel.GoodService),
                        )
                    }
                } else {
                    Text(
                        source,
                        style = MaterialTheme.typography.labelMedium.withSkin(skin.labelFont),
                        color = scheme.onSurfaceVariant,
                        modifier = Modifier.padding(top = 2.dp),
                    )
                }
            }
        }
    }
}

/** Crisp vector clock glyph for unknown / timetable-only status, avoiding platform emoji. */
@Composable
private fun ClockGlyph(color: Color, modifier: Modifier = Modifier) {
    Canvas(modifier) {
        val stroke = size.minDimension * 0.1f
        val radius = size.minDimension / 2f - stroke
        val center = Offset(size.width / 2f, size.height / 2f)
        drawCircle(color, radius = radius, center = center, style = Stroke(width = stroke))
        drawLine(color, center, Offset(center.x, center.y - radius * 0.52f), strokeWidth = stroke, cap = StrokeCap.Round)
        drawLine(color, center, Offset(center.x + radius * 0.38f, center.y + radius * 0.16f), strokeWidth = stroke, cap = StrokeCap.Round)
    }
}

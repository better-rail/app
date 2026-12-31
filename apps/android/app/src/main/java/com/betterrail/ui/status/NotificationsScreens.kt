package com.betterrail.ui.status

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LargeTopAppBar
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.Surface
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.R
import com.betterrail.data.prefs.StationAlert
import com.betterrail.data.push.PushSyncStatus
import com.betterrail.data.stations.Station
import com.betterrail.data.stations.StationSearch
import com.betterrail.data.status.AlertDaySchedule
import com.betterrail.data.status.DayType
import com.betterrail.data.status.MAX_ALERT_STATIONS
import com.betterrail.data.status.RailLine
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.alertLinesFor
import com.betterrail.data.status.knownDayTypes
import com.betterrail.data.status.linesOnlyAtNight
import com.betterrail.data.status.suggestedAlertLineIds
import com.betterrail.data.status.suggestedAlertStationIds
import com.betterrail.data.status.userRoutes
import com.betterrail.data.status.toggleChoice
import com.betterrail.data.telemetry.Analytics
import com.betterrail.notifications.Channels
import com.betterrail.ui.components.LocalSnackbarHostState
import com.betterrail.ui.components.NavigateUpLabel
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.formSheet
import kotlinx.coroutines.launch
import java.text.Collator
import java.util.Locale

// --- Shared summary & leading indicator ------------------------------------------------------------------

internal data class StationAlertSummaryData(
    val selectedLines: List<RailLine>,
    val linesLabel: String,
    val scheduleLabel: String,
    private val isAlways: Boolean,
) {
    /** The lines, plus the schedule only when limited ("Every day" is the default) */
    val label: String get() = if (isAlways) linesLabel else "$linesLabel · $scheduleLabel"

    val accessibilityText: String get() = "$linesLabel, $scheduleLabel"
}

@Composable
internal fun rememberAlertSummary(alert: StationAlert, rail: RailLines, texts: StatusTexts): StationAlertSummaryData {
    val calling = remember(rail, alert.stationId) { rail.alertLinesFor(alert.stationId) }
    val lineIds = alert.lineIds
    val selectedLines = remember(calling, lineIds) {
        if (lineIds == null) calling else calling.filter { it.id in lineIds }
    }
    val linesLabel = when {
        lineIds == null -> stringResource(R.string.stationAlerts_allLines)
        selectedLines.size == 1 -> selectedLines.first().name.forLanguage(texts.language)
        lineIds.size == 1 -> stringResource(R.string.stationAlerts_oneLine)
        else -> stringResource(R.string.stationAlerts_someLines, lineIds.size.toString())
    }
    val schedule = AlertDaySchedule.of(knownDayTypes(alert.dayTypes))
    val scheduleLabel = when (schedule) {
        AlertDaySchedule.Always -> stringResource(R.string.stationAlerts_everyDay)
        AlertDaySchedule.Weekday -> texts.dayTypeLabel(DayType.Weekday)
        AlertDaySchedule.Weekend -> texts.dayTypeLabel(DayType.Weekend)
    }
    return StationAlertSummaryData(selectedLines, linesLabel, scheduleLabel, schedule == AlertDaySchedule.Always)
}

/**
 * Leading indicator for a station alert row: vertical official line-color bars for the lines alerted on (every
 * calling line when watching all), a slashed bell when paused, or a bell when off or the station has no known lines.
 */
@Composable
internal fun StationAlertLeadingIndicator(
    selectedLines: List<RailLine>,
    active: Boolean = true,
    paused: Boolean = false,
) {
    val scheme = MaterialTheme.colorScheme
    val colors = BetterRailTheme.colors
    Box(Modifier.size(40.dp), contentAlignment = Alignment.Center) {
        when {
            paused -> {
                Box(
                    Modifier.size(36.dp).clip(CircleShape).background(scheme.errorContainer),
                    contentAlignment = Alignment.Center,
                ) {
                    TintedIcon(R.drawable.symbol_notifications_off, scheme.onErrorContainer, 18.dp)
                }
            }
            active && selectedLines.isNotEmpty() -> {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(3.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    val count = selectedLines.size.coerceAtMost(4)
                    val barHeight = if (count == 1) 24.dp else 20.dp
                    val barWidth = if (count == 1) 5.dp else 4.dp
                    selectedLines.take(4).forEach { line ->
                        Box(
                            Modifier
                                .width(barWidth)
                                .height(barHeight)
                                .clip(CircleShape)
                                .background(parseHex(line.color)),
                        )
                    }
                }
            }
            active -> {
                Box(
                    Modifier.size(36.dp).clip(CircleShape).background(scheme.primaryContainer),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        Icons.Filled.Notifications,
                        contentDescription = null,
                        tint = scheme.onPrimaryContainer,
                        modifier = Modifier.size(18.dp),
                    )
                }
            }
            else -> {
                Box(
                    Modifier.size(36.dp).clip(CircleShape).background(scheme.surfaceContainerHighest),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        Icons.Outlined.Notifications,
                        contentDescription = null,
                        tint = colors.label,
                        modifier = Modifier.size(18.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun CompactStatusBanner(
    label: String,
    isError: Boolean,
    icon: @Composable () -> Unit,
    actionLabel: String? = null,
    onAction: (() -> Unit)? = null,
) {
    val scheme = MaterialTheme.colorScheme
    val container = if (isError) scheme.errorContainer else scheme.surfaceContainerHigh
    val content = if (isError) scheme.onErrorContainer else scheme.onSurfaceVariant
    Surface(
        shape = RoundedCornerShape(16.dp),
        color = container,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
    ) {
        ListItem(
            colors = ListItemDefaults.colors(
                containerColor = Color.Transparent,
                headlineColor = content,
                leadingIconColor = content,
            ),
            leadingContent = icon,
            headlineContent = {
                Text(
                    label,
                    style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium).withSkin(BetterRailTheme.skin.labelFont),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            },
            trailingContent = if (actionLabel != null && onAction != null) {
                {
                    TextButton(onClick = onAction) {
                        Text(
                            actionLabel,
                            style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(BetterRailTheme.skin.buttonFont),
                            color = if (isError) scheme.onErrorContainer else scheme.primary,
                        )
                    }
                }
            } else {
                null
            },
        )
    }
}

// --- Hub Screen ------------------------------------------------------------------------------------------

/**
 * Station Notifications hub: calm, continuous Material 3 list using `LargeTopAppBar`, `ListItem`,
 * `SwipeToDismissBox` with Snackbar Undo, and modal sheets for picking stations or editing filters
 * (iOS `NotificationsSetupScreen`).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NotificationsScreen(
    onBack: () -> Unit,
    onOpenStationCard: (String) -> Unit,
    viewModel: NotificationsViewModel = hiltViewModel(),
) {
    val rail by viewModel.rail.collectAsStateWithLifecycle()
    val settings by viewModel.settings.collectAsStateWithLifecycle()
    val planned by viewModel.plannedStationIds.collectAsStateWithLifecycle()
    val favorites by viewModel.favorites.collectAsStateWithLifecycle()
    val syncStatus by viewModel.syncStatus.collectAsStateWithLifecycle()
    val texts = rememberStatusTexts(viewModel.stations, rail)
    val haptics = rememberHaptics()
    val context = LocalContext.current
    val snackbar = LocalSnackbarHostState.current
    val scope = rememberCoroutineScope()
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin

    val appPermission = rememberPushPermission(null, onGranted = viewModel::syncAll)
    val stationsChannel = rememberPushPermission(Channels.STATION_ALERTS, onGranted = viewModel::syncAll)
    val limit = rememberStationLimit()

    var showAddSheet by rememberSaveable { mutableStateOf(false) }
    var editingStationId by rememberSaveable { mutableStateOf<String?>(null) }
    // Bumped per station on dismiss so re-adding or undoing always starts a fresh Settled SwipeToDismissBoxState
    val swipeVersion = remember { mutableStateMapOf<String, Int>() }

    val scrollBehavior = TopAppBarDefaults.exitUntilCollapsedScrollBehavior()
    val current = settings

    val alerts = remember(current?.stationAlerts) {
        current?.stationAlerts.orEmpty().filter { viewModel.stations[it.stationId] != null }
    }
    val isFull = current?.stationAlerts.orEmpty().size >= MAX_ALERT_STATIONS
    val appAllowed = appPermission.granted == true
    val channelMuted = appAllowed && stationsChannel.granted == false
    val alertsPaused = alerts.isNotEmpty() && (appPermission.granted == false || channelMuted)
    val syncFailed = PushSyncStatus.Failed in syncStatus.values
    val syncOffline = !syncFailed && PushSyncStatus.Offline in syncStatus.values

    val suggested = remember(alerts, planned, favorites, isFull) {
        if (isFull) emptyList()
        else suggestedAlertStationIds(
            followed = alerts,
            plannedOriginId = planned.first,
            plannedDestinationId = planned.second,
            favoritePairs = favorites.map { it.originId to it.destinationId },
            isKnownStation = { viewModel.stations[it] != null },
            limit = 5,
        )
    }

    val undoLabel = stringResource(R.string.stationAlerts_undo)

    val removeWithUndo = { alert: StationAlert, index: Int ->
        val stationName = viewModel.stations[alert.stationId]?.name(texts.language).orEmpty()
        swipeVersion[alert.stationId] = (swipeVersion[alert.stationId] ?: 0) + 1
        haptics.perform(HapticFeedbackType.ContextClick)
        Analytics.track("station_alert_disabled", mapOf("stationId" to alert.stationId, "source" to "settings"))
        viewModel.unfollowStation(alert.stationId)
        val message = context.getString(R.string.stationAlerts_removedStation, stationName)
        scope.launch {
            snackbar.currentSnackbarData?.dismiss()
            val result = snackbar.showSnackbar(
                message = message,
                actionLabel = undoLabel,
                duration = SnackbarDuration.Long,
            )
            if (result == SnackbarResult.ActionPerformed) {
                Analytics.track("station_alert_restored", mapOf("stationId" to alert.stationId, "source" to "settings"))
                viewModel.restoreStationAlert(alert, atIndex = index)
            }
        }
        Unit
    }

    val quickAdd = quickAdd@{ stationId: String ->
        haptics.perform(HapticFeedbackType.ContextClick)
        if (!limit.allows(alerts, stationId)) return@quickAdd
        stationsChannel.ensure("favorites", R.string.stationAlerts_settingsTitle, R.string.stationAlerts_permissionDenied) { allowed ->
            if (allowed) {
                Analytics.track("station_alert_enabled", mapOf("stationId" to stationId, "source" to "favorites"))
                viewModel.followStation(stationId)
            }
        }
    }

    Scaffold(
        modifier = Modifier.nestedScroll(scrollBehavior.nestedScrollConnection),
        containerColor = scheme.surface,
        topBar = {
            LargeTopAppBar(
                title = {
                    Text(
                        stringResource(R.string.stationAlerts_settingsTitle),
                        style = MaterialTheme.typography.headlineMedium.withSkin(skin.headingFont),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(
                            Icons.AutoMirrored.Filled.ArrowBack,
                            contentDescription = stringResource(NavigateUpLabel),
                        )
                    }
                },
                actions = {
                    if (!isFull) {
                        IconButton(onClick = {
                            haptics.perform(HapticFeedbackType.ContextClick)
                            showAddSheet = true
                        }) {
                            Icon(
                                Icons.Filled.Add,
                                contentDescription = stringResource(R.string.stationAlerts_addStation),
                            )
                        }
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = scheme.surface,
                    scrolledContainerColor = scheme.surfaceContainer,
                    navigationIconContentColor = scheme.onSurface,
                    titleContentColor = scheme.onSurface,
                    actionIconContentColor = scheme.onSurface,
                ),
                scrollBehavior = scrollBehavior,
            )
        },
    ) { padding ->
        if (current == null) return@Scaffold

        LazyColumn(
            modifier = Modifier.fillMaxSize().padding(padding),
            contentPadding = PaddingValues(top = 4.dp, bottom = 32.dp),
        ) {
            // Compact 1-line status banner only when needed
            when {
                appPermission.granted == false && (alerts.isNotEmpty() || !appPermission.canAsk) -> {
                    item(key = "banner-permission") {
                        CompactStatusBanner(
                            label = stringResource(R.string.stationAlerts_notificationsOff),
                            isError = true,
                            icon = { TintedIcon(R.drawable.symbol_notifications_off, scheme.onErrorContainer, 20.dp) },
                            actionLabel = stringResource(
                                if (appPermission.canAsk) R.string.stationAlerts_enableNotifications
                                else R.string.stationAlerts_openSettings,
                            ),
                            onAction = {
                                if (appPermission.canAsk) {
                                    appPermission.ensure("settings", R.string.stationAlerts_settingsTitle, R.string.stationAlerts_permissionDenied) {}
                                } else {
                                    openNotificationSettings(context, null)
                                }
                            },
                        )
                    }
                }
                channelMuted && alerts.isNotEmpty() -> {
                    item(key = "banner-muted") {
                        CompactStatusBanner(
                            label = stringResource(R.string.stationAlerts_alertsMuted),
                            isError = true,
                            icon = { TintedIcon(R.drawable.symbol_notifications_off, scheme.onErrorContainer, 20.dp) },
                            actionLabel = stringResource(R.string.stationAlerts_openSettings),
                            onAction = { openNotificationSettings(context, Channels.STATION_ALERTS) },
                        )
                    }
                }
                appAllowed && syncFailed -> {
                    item(key = "banner-sync-failed") {
                        CompactStatusBanner(
                            label = stringResource(R.string.stationAlerts_syncError),
                            isError = true,
                            icon = { Icon(Icons.Filled.Warning, contentDescription = null, modifier = Modifier.size(20.dp)) },
                            actionLabel = stringResource(R.string.common_tryAgain),
                            onAction = {
                                haptics.perform(HapticFeedbackType.ContextClick)
                                viewModel.syncAll()
                            },
                        )
                    }
                }
                appAllowed && syncOffline -> {
                    item(key = "banner-sync-offline") {
                        CompactStatusBanner(
                            label = stringResource(R.string.stationAlerts_offline),
                            isError = false,
                            icon = { TintedIcon(R.drawable.symbol_wifi_off, scheme.onSurfaceVariant, 20.dp) },
                        )
                    }
                }
            }

            // Section 1: Your stations (always present for calm, continuous 0 <-> 1 <-> N transitions)
            item(key = "header-stations") {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .padding(start = 16.dp, end = 8.dp, top = 12.dp, bottom = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        stringResource(R.string.stationAlerts_stations),
                        style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
                        color = scheme.onSurfaceVariant,
                        modifier = Modifier.weight(1f).semantics { heading() },
                    )
                }
            }

            itemsIndexed(alerts, key = { _, a -> "followed-${a.stationId}" }) { index, alert ->
                val station = viewModel.stations[alert.stationId] ?: return@itemsIndexed
                val name = station.name(texts.language)
                val summary = rememberAlertSummary(alert, rail, texts)

                Column(Modifier.animateItem()) {
                    key(alert.stationId, swipeVersion[alert.stationId] ?: 0) {
                        val dismissState = rememberSwipeToDismissBoxState()
                        SwipeToDismissBox(
                            state = dismissState,
                            enableDismissFromStartToEnd = false,
                            enableDismissFromEndToStart = true,
                            onDismiss = { direction ->
                                if (direction == SwipeToDismissBoxValue.EndToStart) {
                                    removeWithUndo(alert, index)
                                }
                            },
                            backgroundContent = {
                                Box(
                                    Modifier
                                        .fillMaxSize()
                                        .background(scheme.errorContainer)
                                        .padding(horizontal = 24.dp),
                                    contentAlignment = Alignment.CenterEnd,
                                ) {
                                    Icon(
                                        Icons.Outlined.Delete,
                                        contentDescription = stringResource(R.string.stationAlerts_remove),
                                        tint = scheme.onErrorContainer,
                                    )
                                }
                            },
                        ) {
                            ListItem(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable(role = Role.Button) {
                                        haptics.perform(HapticFeedbackType.ContextClick)
                                        editingStationId = alert.stationId
                                    }
                                    .semantics(mergeDescendants = true) {
                                        contentDescription = "$name, ${summary.accessibilityText}"
                                    },
                                colors = ListItemDefaults.colors(containerColor = scheme.surface),
                                leadingContent = {
                                    StationAlertLeadingIndicator(
                                        selectedLines = summary.selectedLines,
                                        active = true,
                                        paused = alertsPaused,
                                    )
                                },
                                headlineContent = {
                                    Text(
                                        name,
                                        style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                },
                                supportingContent = {
                                    Text(
                                        summary.label,
                                        style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                                        color = scheme.onSurfaceVariant,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                },
                                trailingContent = {
                                    Icon(
                                        Icons.AutoMirrored.Filled.KeyboardArrowRight,
                                        contentDescription = null,
                                        tint = scheme.onSurfaceVariant,
                                    )
                                },
                            )
                        }
                    }
                    HorizontalDivider(
                        modifier = Modifier.padding(start = 72.dp),
                        color = scheme.outlineVariant.copy(alpha = 0.5f),
                    )
                }
            }

            item(key = "add-station-row") {
                if (!isFull) {
                    ListItem(
                        modifier = Modifier
                            .animateItem()
                            .fillMaxWidth()
                            .clickable(role = Role.Button) {
                                haptics.perform(HapticFeedbackType.ContextClick)
                                showAddSheet = true
                            },
                        colors = ListItemDefaults.colors(containerColor = scheme.surface),
                        leadingContent = {
                            Box(Modifier.size(40.dp), contentAlignment = Alignment.Center) {
                                Box(
                                    Modifier.size(36.dp).clip(CircleShape).background(scheme.primaryContainer),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Icon(
                                        Icons.Filled.Add,
                                        contentDescription = null,
                                        tint = scheme.onPrimaryContainer,
                                        modifier = Modifier.size(20.dp),
                                    )
                                }
                            }
                        },
                        headlineContent = {
                            Text(
                                stringResource(R.string.stationAlerts_addStation),
                                style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                                color = scheme.primary,
                            )
                        },
                    )
                } else {
                    Text(
                        stringResource(R.string.stationAlerts_stationLimit),
                        style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
                        color = scheme.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                    )
                }
            }

            item(key = "what-you-get") {
                Text(
                    stringResource(R.string.stationAlerts_whatYouGet),
                    style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
                    color = scheme.onSurfaceVariant,
                    modifier = Modifier.animateItem().padding(horizontal = 16.dp, vertical = 12.dp),
                )
            }

            // Section 2: From your routes
            if (suggested.isNotEmpty()) {
                item(key = "header-routes") {
                    Text(
                        stringResource(R.string.stationAlerts_fromYourRoutes),
                        style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
                        color = scheme.onSurfaceVariant,
                        modifier = Modifier
                            .animateItem()
                            .padding(start = 16.dp, end = 16.dp, top = 24.dp, bottom = 4.dp)
                            .semantics { heading() },
                    )
                }
                itemsIndexed(suggested, key = { _, id -> "suggested-$id" }) { index, stationId ->
                    val station = viewModel.stations[stationId] ?: return@itemsIndexed
                    val name = station.name(texts.language)
                    val lineIds = remember(rail, stationId, planned, favorites) {
                        rail.suggestedAlertLineIds(stationId, userRoutes(planned.first, planned.second, favorites.map { it.originId to it.destinationId }))
                    }
                    val summary = rememberAlertSummary(StationAlert(stationId, lineIds), rail, texts)
                    Column(Modifier.animateItem()) {
                        ListItem(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(role = Role.Button) { quickAdd(stationId) },
                            // Laid out like a followed station, so a suggestion keeps its look when it's added
                            leadingContent = { StationAlertLeadingIndicator(selectedLines = summary.selectedLines) },
                            supportingContent = {
                                Text(
                                    summary.linesLabel,
                                    style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                                    color = scheme.onSurfaceVariant,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            },
                            colors = ListItemDefaults.colors(containerColor = scheme.surface),
                            headlineContent = {
                                Text(
                                    name,
                                    style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            },
                            trailingContent = {
                                FilledTonalIconButton(
                                    onClick = { quickAdd(stationId) },
                                    modifier = Modifier.size(36.dp),
                                    colors = IconButtonDefaults.filledTonalIconButtonColors(
                                        containerColor = scheme.primaryContainer,
                                        contentColor = scheme.onPrimaryContainer,
                                    ),
                                ) {
                                    Icon(
                                        Icons.Filled.Add,
                                        contentDescription = "${stringResource(R.string.common_add)}: $name",
                                        modifier = Modifier.size(18.dp),
                                    )
                                }
                            },
                        )
                        if (index < suggested.lastIndex) {
                            HorizontalDivider(
                                modifier = Modifier.padding(start = 72.dp),
                                color = scheme.outlineVariant.copy(alpha = 0.5f),
                            )
                        }
                    }
                }
            }

            item(key = "nav-pad") { Spacer(Modifier.navigationBarsPadding()) }
        }
    }

    if (showAddSheet) {
        AddStationsSheet(
            viewModel = viewModel,
            onDismiss = { showAddSheet = false },
        )
    }

    editingStationId?.let { stationId ->
        val alertIndex = alerts.indexOfFirst { it.stationId == stationId }
        val currentAlert = alerts.getOrNull(alertIndex)
        val actions = rememberStationAlert(stationId, "settings", current?.stationAlerts.orEmpty(), viewModel)
        StationAlertSheet(
            stationId = stationId,
            actions = actions,
            station = viewModel.stations[stationId],
            rail = rail,
            texts = texts,
            onOpenStationCard = {
                editingStationId = null
                Analytics.track("station_alert_opened", mapOf("stationId" to stationId))
                onOpenStationCard(stationId)
            },
            onRemove = {
                editingStationId = null
                if (currentAlert != null) {
                    removeWithUndo(currentAlert, alertIndex)
                } else {
                    actions.turnOff()
                }
            },
            onDismiss = { editingStationId = null },
        )
    }
}

// --- Sheet 1: Add Stations -------------------------------------------------------------------------------

/**
 * Modal bottom sheet for searching and selecting stations: compact `FilterChip`s for the rider's routes
 * (frozen on open) above a clean native `ListItem` + `Checkbox` list of all stations (iOS `AddStationsSheet`).
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
internal fun AddStationsSheet(
    viewModel: NotificationsViewModel,
    onDismiss: () -> Unit,
) {
    val settings by viewModel.settings.collectAsStateWithLifecycle()
    val planned by viewModel.plannedStationIds.collectAsStateWithLifecycle()
    val favorites by viewModel.favorites.collectAsStateWithLifecycle()
    val haptics = rememberHaptics()
    val language = currentLanguage()
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val permission = rememberPushPermission(Channels.STATION_ALERTS, onGranted = viewModel::syncAll)
    val limit = rememberStationLimit()

    var query by rememberSaveable { mutableStateOf("") }
    val search = remember(viewModel.stations) { StationSearch(viewModel.stations.stations) }
    val routeStationIds = remember {
        suggestedAlertStationIds(
            followed = emptyList(),
            plannedOriginId = planned.first,
            plannedDestinationId = planned.second,
            favoritePairs = favorites.map { it.originId to it.destinationId },
            isKnownStation = { viewModel.stations[it] != null },
        )
    }
    val routeStations = remember(routeStationIds) { routeStationIds.mapNotNull { viewModel.stations[it] } }
    val allSorted = remember(viewModel.stations, language) {
        val collator = Collator.getInstance(Locale.forLanguageTag(language.code))
        viewModel.stations.stations.sortedWith { a, b -> collator.compare(a.name(language), b.name(language)) }
    }
    val searchResults = remember(query, search) {
        if (query.isBlank()) emptyList() else search.search(query)
    }
    val alerts = settings?.stationAlerts.orEmpty()
    val followed = remember(alerts) { alerts.map { it.stationId }.toSet() }

    val toggle = { stationId: String ->
        haptics.perform(HapticFeedbackType.ContextClick)
        if (stationId in followed) {
            Analytics.track("station_alert_disabled", mapOf("stationId" to stationId, "source" to "select_stations"))
            viewModel.unfollowStation(stationId)
        } else if (limit.allows(alerts, stationId)) {
            permission.ensure("select_stations", R.string.stationAlerts_settingsTitle, R.string.stationAlerts_permissionDenied) { allowed ->
                if (allowed) {
                    Analytics.track("station_alert_enabled", mapOf("stationId" to stationId, "source" to "select_stations"))
                    viewModel.followStation(stationId)
                }
            }
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.formSheet,
    ) {
        Column(Modifier.fillMaxWidth().fillMaxHeight(0.90f)) {
            Row(
                Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp, bottom = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    stringResource(R.string.stationAlerts_selectStations),
                    style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.headingFont),
                    color = scheme.onSurface,
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = onDismiss) {
                    Text(
                        stringResource(R.string.common_done),
                        style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.buttonFont),
                    )
                }
            }

            OutlinedTextField(
                value = query,
                onValueChange = { query = it },
                singleLine = true,
                shape = CircleShape,
                leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
                trailingIcon = if (query.isNotEmpty()) {
                    {
                        IconButton(onClick = { query = "" }) {
                            Icon(Icons.Filled.Clear, contentDescription = stringResource(R.string.common_close))
                        }
                    }
                } else {
                    null
                },
                placeholder = { Text(stringResource(R.string.selectStation_placeholder)) },
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
            )

            LazyColumn(
                Modifier.fillMaxSize(),
                contentPadding = PaddingValues(top = 8.dp, bottom = 16.dp),
            ) {
                if (query.isNotBlank()) {
                    if (searchResults.isEmpty()) {
                        item(key = "empty-search") {
                            Text(
                                stringResource(R.string.stationAlerts_noMatchingStations),
                                style = MaterialTheme.typography.bodyLarge.withSkin(skin.labelFont),
                                color = scheme.onSurfaceVariant,
                                modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 32.dp),
                            )
                        }
                    } else {
                        itemsIndexed(searchResults, key = { _, s -> "search-${s.id}" }) { index, station ->
                            PickerListItem(
                                name = station.name(language),
                                checked = station.id in followed,
                                showDivider = index < searchResults.lastIndex,
                                onToggle = { toggle(station.id) },
                            )
                        }
                    }
                } else {
                    if (routeStations.isNotEmpty()) {
                        item(key = "routes-chips") {
                            Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
                                Text(
                                    stringResource(R.string.stationAlerts_fromYourRoutes),
                                    style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
                                    color = scheme.onSurfaceVariant,
                                    modifier = Modifier.padding(bottom = 8.dp).semantics { heading() },
                                )
                                FlowRow(
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    verticalArrangement = Arrangement.spacedBy(4.dp),
                                ) {
                                    routeStations.forEach { station ->
                                        val selected = station.id in followed
                                        FilterChip(
                                            selected = selected,
                                            onClick = { toggle(station.id) },
                                            label = {
                                                Text(
                                                    station.name(language),
                                                    style = MaterialTheme.typography.labelLarge.withSkin(skin.labelFont),
                                                )
                                            },
                                            leadingIcon = if (selected) {
                                                { Icon(Icons.Filled.Check, contentDescription = null, modifier = Modifier.size(18.dp)) }
                                            } else {
                                                null
                                            },
                                        )
                                    }
                                }
                            }
                        }
                    }
                    item(key = "header-all") {
                        Text(
                            stringResource(R.string.stationAlerts_allStations),
                            style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
                            color = scheme.onSurfaceVariant,
                            modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 4.dp).semantics { heading() },
                        )
                    }
                    itemsIndexed(allSorted, key = { _, s -> "all-${s.id}" }) { index, station ->
                        PickerListItem(
                            name = station.name(language),
                            checked = station.id in followed,
                            showDivider = index < allSorted.lastIndex,
                            onToggle = { toggle(station.id) },
                        )
                    }
                }
                item(key = "nav-pad") { Spacer(Modifier.navigationBarsPadding()) }
            }
        }
    }
}

@Composable
private fun PickerListItem(
    name: String,
    checked: Boolean,
    showDivider: Boolean,
    onToggle: () -> Unit,
) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Column {
        ListItem(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(role = Role.Checkbox, onClick = onToggle),
            colors = ListItemDefaults.colors(containerColor = Color.Transparent),
            headlineContent = {
                Text(
                    name,
                    style = MaterialTheme.typography.bodyLarge.copy(
                        fontWeight = if (checked) FontWeight.Medium else FontWeight.Normal,
                    ).withSkin(skin.labelFont),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            },
            trailingContent = {
                Checkbox(checked = checked, onCheckedChange = null)
            },
        )
        if (showDivider) {
            HorizontalDivider(
                modifier = Modifier.padding(start = 16.dp),
                color = scheme.outlineVariant.copy(alpha = 0.45f),
            )
        }
    }
}

// --- Sheet 2: Station Alert Configuration ----------------------------------------------------------------

/**
 * Reusable Material 3 bottom sheet for configuring a station's alerts: lines (`ListItem` + `Checkbox`),
 * schedule (`SingleChoiceSegmentedButtonRow`), optional Station details link, and direct `Remove` action
 * (iOS `StationAlertSheet`).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun StationAlertSheet(
    stationId: String,
    actions: StationAlertActions,
    station: Station?,
    rail: RailLines,
    texts: StatusTexts,
    onOpenStationCard: (() -> Unit)? = null,
    onRemove: (() -> Unit)? = null,
    onDismiss: () -> Unit,
) {
    if (station == null) return
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val context = LocalContext.current
    val alert = actions.alert
    val lines = remember(rail, stationId) { rail.alertLinesFor(stationId) }
    val nightOnly = remember(rail, stationId) { rail.linesOnlyAtNight(stationId) }
    val denied = alert != null && actions.permission.granted == false

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.formSheet,
    ) {
        Column(
            Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(bottom = 20.dp)
                .navigationBarsPadding(),
        ) {
            // Clean station title header (no photo, no repeated subtitle)
            Text(
                station.name(texts.language),
                style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.headingFont),
                color = scheme.onSurface,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 20.dp)
                    .padding(bottom = 12.dp)
                    .semantics { heading() },
            )

            if (denied) {
                CompactStatusBanner(
                    label = stringResource(R.string.stationAlerts_notificationsOff),
                    isError = true,
                    icon = { TintedIcon(R.drawable.symbol_notifications_off, scheme.onErrorContainer, 20.dp) },
                    actionLabel = stringResource(R.string.stationAlerts_openSettings),
                    onAction = { openNotificationSettings(context, Channels.STATION_ALERTS) },
                )
                Spacer(Modifier.height(8.dp))
            }

            if (alert != null) {
                if (lines.size > 1) {
                    Text(
                        stringResource(R.string.stationAlerts_linesHint),
                        style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
                        color = scheme.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 20.dp, vertical = 6.dp).semantics { heading() },
                    )
                    SheetLineItem(
                        label = stringResource(R.string.stationAlerts_allLines),
                        colorHex = null,
                        checked = alert.lineIds == null,
                        onClick = { if (alert.lineIds != null) actions.setLines(null) },
                    )
                    lines.forEach { line ->
                        HorizontalDivider(
                            modifier = Modifier.padding(start = 20.dp),
                            color = scheme.outlineVariant.copy(alpha = 0.45f),
                        )
                        SheetLineItem(
                            label = line.name.forLanguage(texts.language),
                            detail = if (line.id in nightOnly) stringResource(R.string.stationAlerts_nightOnly) else null,
                            colorHex = line.color,
                            checked = alert.lineIds?.contains(line.id) == true,
                            onClick = {
                                actions.setLines(toggleChoice(alert.lineIds, line.id, lines.map { it.id }))
                            },
                        )
                    }
                    Spacer(Modifier.height(12.dp))
                }

                // Schedule
                val saved = knownDayTypes(alert.dayTypes)
                val current = AlertDaySchedule.of(saved)
                Text(
                    stringResource(R.string.stationAlerts_travelDays),
                    style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
                    color = scheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 20.dp, vertical = 6.dp).semantics { heading() },
                )
                val options = AlertDaySchedule.entries
                SingleChoiceSegmentedButtonRow(
                    Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 4.dp),
                ) {
                    options.forEachIndexed { index, schedule ->
                        SegmentedButton(
                            selected = schedule == current,
                            onClick = { if (schedule.dayTypes != saved) actions.setDays(schedule.dayTypes) },
                            shape = SegmentedButtonDefaults.itemShape(index, options.size),
                        ) {
                            Text(
                                when (schedule) {
                                    AlertDaySchedule.Always -> stringResource(R.string.stationAlerts_everyDay)
                                    AlertDaySchedule.Weekday -> texts.dayTypeLabel(DayType.Weekday)
                                    AlertDaySchedule.Weekend -> texts.dayTypeLabel(DayType.Weekend)
                                },
                                style = MaterialTheme.typography.labelLarge.withSkin(skin.labelFont),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }

                Spacer(Modifier.height(12.dp))
                HorizontalDivider(color = scheme.outlineVariant.copy(alpha = 0.5f))

                if (onOpenStationCard != null) {
                    ListItem(
                        modifier = Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onOpenStationCard),
                        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                        leadingContent = {
                            Icon(
                                painter = painterResource(R.drawable.symbol_train),
                                contentDescription = null,
                                tint = scheme.primary,
                                modifier = Modifier.size(20.dp),
                            )
                        },
                        headlineContent = {
                            Text(
                                stringResource(R.string.stationAlerts_openStationCard),
                                style = MaterialTheme.typography.bodyLarge.withSkin(skin.labelFont),
                            )
                        },
                        trailingContent = {
                            Icon(
                                Icons.AutoMirrored.Filled.KeyboardArrowRight,
                                contentDescription = null,
                                tint = scheme.onSurfaceVariant,
                            )
                        },
                    )
                }

                ListItem(
                    modifier = Modifier.fillMaxWidth().clickable(role = Role.Button) {
                        if (onRemove != null) {
                            onRemove()
                        } else {
                            actions.turnOff()
                            onDismiss()
                        }
                    },
                    colors = ListItemDefaults.colors(
                        containerColor = Color.Transparent,
                        headlineColor = scheme.error,
                        leadingIconColor = scheme.error,
                    ),
                    leadingContent = {
                        Icon(Icons.Outlined.Delete, contentDescription = null, modifier = Modifier.size(22.dp))
                    },
                    headlineContent = {
                        Text(
                            stringResource(R.string.stationAlerts_remove),
                            style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                        )
                    },
                )
            } else {
                Button(
                    onClick = { actions.turnOn {} },
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
                ) {
                    Text(stringResource(R.string.stationAlerts_toggle))
                }
            }
        }
    }
}

@Composable
private fun SheetLineItem(label: String, colorHex: String?, checked: Boolean, detail: String? = null, onClick: () -> Unit) {
    val skin = BetterRailTheme.skin
    ListItem(
        modifier = Modifier.fillMaxWidth().clickable(role = Role.Checkbox, onClick = onClick),
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
        leadingContent = if (colorHex != null) {
            {
                Box(Modifier.width(4.dp).height(20.dp).clip(CircleShape).background(parseHex(colorHex)))
            }
        } else {
            null
        },
        headlineContent = {
            Text(
                label,
                style = MaterialTheme.typography.bodyLarge.copy(
                    fontWeight = if (checked) FontWeight.Medium else FontWeight.Normal,
                ).withSkin(skin.labelFont),
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        },
        supportingContent = detail?.let {
            {
                Text(
                    it,
                    style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        },
        trailingContent = {
            Checkbox(checked = checked, onCheckedChange = null)
        },
    )
}

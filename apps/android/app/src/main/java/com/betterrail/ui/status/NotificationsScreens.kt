package com.betterrail.ui.status

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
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
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil3.compose.AsyncImage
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
import com.betterrail.data.status.suggestedAlertStationIds
import com.betterrail.data.status.toggleChoice
import com.betterrail.data.telemetry.Analytics
import com.betterrail.notifications.Channels
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.formSheet
import java.text.Collator
import java.util.Locale

// --- Shared summary & building blocks --------------------------------------------------------------------

internal data class StationAlertSummaryData(
    val selectedLines: List<RailLine>,
    val linesLabel: String,
    val scheduleLabel: String,
) {
    val spoken: String get() = "$linesLabel, $scheduleLabel"
}

@Composable
internal fun rememberAlertSummary(alert: StationAlert, rail: RailLines, texts: StatusTexts): StationAlertSummaryData {
    val calling = remember(alert.stationId) { rail.alertLinesFor(alert.stationId) }
    val lineIds = alert.lineIds
    val selectedLines = remember(calling, lineIds) {
        if (lineIds == null) emptyList() else calling.filter { it.id in lineIds }
    }
    val linesLabel = when {
        lineIds == null -> stringResource(R.string.stationAlerts_allLines)
        selectedLines.size == 1 -> selectedLines.first().name.forLanguage(texts.language)
        lineIds.size == 1 -> stringResource(R.string.stationAlerts_oneLine)
        else -> stringResource(R.string.stationAlerts_someLines, lineIds.size.toString())
    }
    val schedule = AlertDaySchedule.of(knownDayTypes(alert.dayTypes))
    val scheduleLabel = when (schedule) {
        AlertDaySchedule.Always -> stringResource(R.string.stationAlerts_always)
        AlertDaySchedule.Weekday -> texts.dayTypeLabel(DayType.Weekday)
        AlertDaySchedule.Weekend -> texts.dayTypeLabel(DayType.Weekend)
    }
    return StationAlertSummaryData(selectedLines, linesLabel, scheduleLabel)
}

@Composable
internal fun StationAlertSummaryRow(summary: StationAlertSummaryData, modifier: Modifier = Modifier) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Row(
        modifier = modifier,
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (summary.selectedLines.isNotEmpty()) {
            Row(horizontalArrangement = Arrangement.spacedBy(3.dp), verticalAlignment = Alignment.CenterVertically) {
                summary.selectedLines.take(4).forEach { line ->
                    Box(Modifier.size(7.dp).clip(CircleShape).background(parseHex(line.color)))
                }
            }
        }
        Text(
            "${summary.linesLabel} · ${summary.scheduleLabel}",
            style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
            color = scheme.onSurfaceVariant,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
internal fun StationAlertAvatar(imageUri: String?, size: Dp = 44.dp) {
    val mod = Modifier.size(size).clip(CircleShape)
    if (imageUri != null) {
        AsyncImage(imageUri, null, contentScale = ContentScale.Crop, modifier = mod)
    } else {
        Box(mod.background(statusPillContainer()))
    }
}

@Composable
internal fun AlertsPausedBanner(
    title: String,
    message: String,
    buttonLabel: String,
    onAction: () -> Unit,
) {
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Surface(
        shape = RoundedCornerShape(18.dp),
        color = colors.destroy.tinted(if (colors.isDark) 0.16f else 0.09f),
        border = BorderStroke(1.dp, colors.destroy.copy(alpha = 0.30f)),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
                TintedIcon(R.drawable.symbol_notifications_off, colors.destroy, 20.dp, Modifier.padding(top = 2.dp))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(
                        title,
                        style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                        color = colors.destroy,
                    )
                    Text(
                        message,
                        style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                        color = scheme.onSurface,
                    )
                }
            }
            Button(
                onClick = onAction,
                shape = CircleShape,
                colors = ButtonDefaults.buttonColors(
                    containerColor = scheme.primary,
                    contentColor = scheme.onPrimary,
                ),
            ) {
                Text(
                    buttonLabel,
                    style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.buttonFont),
                )
            }
        }
    }
}

// --- Hub Screen ------------------------------------------------------------------------------------------

/**
 * Station Notifications hub: single screen managing followed stations, quick-add suggestions from the rider's
 * planned and favorite routes, permission/channel/sync status banners, and modal sheets for picking stations or
 * editing per-station filters (iOS `NotificationsSetupScreen`).
 */
@Composable
fun NotificationsScreen(
    onBack: () -> Unit,
    onOpenStationCard: (String) -> Unit,
    viewModel: NotificationsViewModel = hiltViewModel(),
) {
    val settings by viewModel.settings.collectAsStateWithLifecycle()
    val planned by viewModel.plannedStationIds.collectAsStateWithLifecycle()
    val favorites by viewModel.favorites.collectAsStateWithLifecycle()
    val syncStatus by viewModel.syncStatus.collectAsStateWithLifecycle()
    val texts = rememberStatusTexts(viewModel.stations, viewModel.rail)
    val haptics = rememberHaptics()
    val context = LocalContext.current
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin

    val appPermission = rememberPushPermission(null, onGranted = viewModel::syncAll)
    val stationsChannel = rememberPushPermission(Channels.STATION_ALERTS, onGranted = viewModel::syncAll)
    val limit = rememberStationLimit()

    var showAddSheet by rememberSaveable { mutableStateOf(false) }
    var editingStationId by rememberSaveable { mutableStateOf<String?>(null) }
    var showTurnOffAllConfirm by rememberSaveable { mutableStateOf(false) }

    val current = settings
    if (current == null) {
        StatusScaffold(stringResource(R.string.stationAlerts_settingsTitle), onBack) {}
        return
    }

    val alerts = remember(current.stationAlerts) {
        current.stationAlerts.filter { viewModel.stations[it.stationId] != null }
    }
    val isFull = alerts.size >= MAX_ALERT_STATIONS
    val appAllowed = appPermission.granted == true
    val channelMuted = appAllowed && stationsChannel.granted == false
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
            limit = if (alerts.isEmpty()) 4 else 5,
        )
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

    StatusScaffold(
        title = stringResource(R.string.stationAlerts_settingsTitle),
        onBack = onBack,
        actions = {
            if (alerts.isNotEmpty() && !isFull) {
                IconButton(onClick = {
                    haptics.perform(HapticFeedbackType.ContextClick)
                    showAddSheet = true
                }) {
                    Icon(
                        Icons.Filled.Add,
                        contentDescription = stringResource(R.string.stationAlerts_addStation),
                        tint = scheme.onSurface,
                    )
                }
            }
        },
    ) { modifier ->
        Column(
            modifier
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(top = 8.dp, bottom = 28.dp)
                .navigationBarsPadding()
                .animateContentSize(),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            if (alerts.isEmpty()) {
                EmptyNotificationsHero(
                    denied = appPermission.granted == false && !appPermission.canAsk,
                    onChooseStations = {
                        haptics.perform(HapticFeedbackType.ContextClick)
                        showAddSheet = true
                    },
                    onOpenSettings = { openNotificationSettings(context, null) },
                )
            } else {
                when {
                    appPermission.granted == false -> {
                        AlertsPausedBanner(
                            title = stringResource(R.string.stationAlerts_alertsPaused),
                            message = stringResource(R.string.stationAlerts_offWarningStations),
                            buttonLabel = stringResource(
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
                    channelMuted -> {
                        AlertsPausedBanner(
                            title = stringResource(R.string.stationAlerts_alertsPaused),
                            message = stringResource(R.string.stationAlerts_channelMuted),
                            buttonLabel = stringResource(R.string.stationAlerts_openSettings),
                            onAction = { openNotificationSettings(context, Channels.STATION_ALERTS) },
                        )
                    }
                    appAllowed && syncFailed -> {
                        SyncFailedBanner(onRetry = {
                            haptics.perform(HapticFeedbackType.ContextClick)
                            viewModel.syncAll()
                        })
                    }
                    appAllowed && syncOffline -> {
                        SyncOfflineBanner()
                    }
                }

                // Followed stations section
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(
                        Modifier.fillMaxWidth().padding(horizontal = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            stringResource(R.string.stationAlerts_stations),
                            style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
                            color = scheme.onSurfaceVariant,
                            modifier = Modifier.weight(1f).semantics { heading() },
                        )
                        Text(
                            if (alerts.size >= 20) "${alerts.size} / $MAX_ALERT_STATIONS"
                            else pluralStringResource(R.plurals.stationAlerts_stationCount, alerts.size, alerts.size),
                            style = MaterialTheme.typography.labelMedium.withSkin(skin.labelFont),
                            color = scheme.onSurfaceVariant,
                        )
                    }

                    val rowCount = alerts.size + if (isFull) 0 else 1
                    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        alerts.forEachIndexed { index, alert ->
                            val station = viewModel.stations[alert.stationId] ?: return@forEachIndexed
                            FollowedStationRow(
                                station = station,
                                alert = alert,
                                rail = viewModel.rail,
                                texts = texts,
                                shape = statusGroupedItemShape(index, rowCount),
                                onClick = {
                                    haptics.perform(HapticFeedbackType.ContextClick)
                                    editingStationId = alert.stationId
                                },
                            )
                        }
                        if (!isFull) {
                            AddStationActionRow(
                                shape = statusGroupedItemShape(alerts.size, rowCount),
                                onClick = {
                                    haptics.perform(HapticFeedbackType.ContextClick)
                                    showAddSheet = true
                                },
                            )
                        }
                    }

                    if (isFull) {
                        Text(
                            stringResource(R.string.stationAlerts_stationLimit),
                            style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
                            color = scheme.onSurfaceVariant,
                            modifier = Modifier.padding(horizontal = 4.dp),
                        )
                    }
                }
            }

            if (suggested.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        stringResource(R.string.stationAlerts_fromYourRoutes),
                        style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
                        color = scheme.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 4.dp).semantics { heading() },
                    )
                    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        suggested.forEachIndexed { index, stationId ->
                            val station = viewModel.stations[stationId] ?: return@forEachIndexed
                            SuggestedStationRow(
                                name = station.name(texts.language),
                                imageUri = station.imageUri,
                                shape = statusGroupedItemShape(index, suggested.size),
                                onAdd = { quickAdd(stationId) },
                            )
                        }
                    }
                }
            }

            if (alerts.isNotEmpty()) {
                Surface(
                    onClick = {
                        haptics.perform(HapticFeedbackType.ContextClick)
                        showTurnOffAllConfirm = true
                    },
                    shape = StatusCardShape,
                    color = statusCardContainer(),
                    modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) { role = Role.Button },
                ) {
                    Row(
                        Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.Center,
                    ) {
                        TintedIcon(R.drawable.symbol_notifications_off, colors.destroy, 18.dp)
                        Spacer(Modifier.width(8.dp))
                        Text(
                            stringResource(R.string.stationAlerts_turnOffAll),
                            style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.buttonFont),
                            color = colors.destroy,
                        )
                    }
                }
            }

            Text(
                stringResource(R.string.stationAlerts_note),
                style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
                color = scheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 4.dp),
            )
        }
    }

    if (showTurnOffAllConfirm) {
        AlertDialog(
            onDismissRequest = { showTurnOffAllConfirm = false },
            title = { Text(stringResource(R.string.stationAlerts_turnOffAllTitle)) },
            text = { Text(stringResource(R.string.stationAlerts_turnOffAllMessage)) },
            confirmButton = {
                TextButton(onClick = {
                    showTurnOffAllConfirm = false
                    Analytics.track("station_alerts_cleared_all", mapOf("source" to "settings", "count" to alerts.size))
                    viewModel.unfollowAllStations()
                }) {
                    Text(stringResource(R.string.stationAlerts_turnOffConfirm), color = colors.destroy)
                }
            },
            dismissButton = {
                TextButton(onClick = { showTurnOffAllConfirm = false }) {
                    Text(stringResource(R.string.common_cancel))
                }
            },
        )
    }

    if (showAddSheet) {
        AddStationsSheet(
            viewModel = viewModel,
            onDismiss = { showAddSheet = false },
        )
    }

    editingStationId?.let { stationId ->
        val actions = rememberStationAlert(stationId, "settings", current.stationAlerts, viewModel)
        StationAlertSheet(
            stationId = stationId,
            actions = actions,
            station = viewModel.stations[stationId],
            rail = viewModel.rail,
            texts = texts,
            onOpenStationCard = {
                editingStationId = null
                Analytics.track("station_alert_opened", mapOf("stationId" to stationId))
                onOpenStationCard(stationId)
            },
            onDismiss = { editingStationId = null },
        )
    }
}

@Composable
private fun EmptyNotificationsHero(
    denied: Boolean,
    onChooseStations: () -> Unit,
    onOpenSettings: () -> Unit,
) {
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val badgeTint = if (denied) colors.destroy else scheme.primary
    Card(
        shape = StatusHeroShape,
        colors = CardDefaults.cardColors(containerColor = statusCardContainer()),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(
            Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 28.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Box(
                Modifier.size(60.dp).clip(CircleShape).background(badgeTint.tinted(if (colors.isDark) 0.22f else 0.12f)),
                contentAlignment = Alignment.Center,
            ) {
                if (denied) {
                    TintedIcon(R.drawable.symbol_notifications_off, badgeTint, 28.dp)
                } else {
                    Icon(Icons.Filled.Notifications, contentDescription = null, tint = badgeTint, modifier = Modifier.size(28.dp))
                }
            }
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    stringResource(R.string.stationAlerts_emptyTitle),
                    style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.Bold).withSkin(skin.headingFont),
                    color = scheme.onSurface,
                    textAlign = TextAlign.Center,
                )
                Text(
                    stringResource(R.string.stationAlerts_setupContent),
                    style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                    color = scheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                )
            }
            if (denied) {
                Text(
                    stringResource(R.string.stationAlerts_permissionDenied),
                    style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
                    color = colors.destroy,
                    textAlign = TextAlign.Center,
                )
                Button(
                    onClick = onOpenSettings,
                    shape = CircleShape,
                    modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                ) {
                    Text(
                        stringResource(R.string.stationAlerts_openSettings),
                        style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.buttonFont),
                    )
                }
            } else {
                Button(
                    onClick = onChooseStations,
                    shape = CircleShape,
                    modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                ) {
                    Icon(Icons.Filled.Add, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(
                        stringResource(R.string.stationAlerts_selectStations),
                        style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.buttonFont),
                    )
                }
            }
        }
    }
}

@Composable
private fun FollowedStationRow(
    station: Station,
    alert: StationAlert,
    rail: RailLines,
    texts: StatusTexts,
    shape: Shape,
    onClick: () -> Unit,
) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val name = station.name(texts.language)
    val summary = rememberAlertSummary(alert, rail, texts)
    Surface(
        onClick = onClick,
        shape = shape,
        color = statusCardContainer(),
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {
            role = Role.Button
            contentDescription = "$name, ${summary.spoken}"
        },
    ) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 66.dp).padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            StationAlertAvatar(station.imageUri, size = 42.dp)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(
                    name,
                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                    color = scheme.onSurface,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                StationAlertSummaryRow(summary)
            }
            Icon(
                Icons.AutoMirrored.Filled.KeyboardArrowRight,
                contentDescription = null,
                tint = scheme.onSurfaceVariant.copy(alpha = 0.7f),
                modifier = Modifier.size(20.dp),
            )
        }
    }
}

@Composable
private fun AddStationActionRow(shape: Shape, onClick: () -> Unit) {
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Surface(
        onClick = onClick,
        shape = shape,
        color = statusCardContainer(),
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) { role = Role.Button },
    ) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 60.dp).padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(
                Modifier.size(42.dp).clip(CircleShape).background(scheme.primary.tinted(if (colors.isDark) 0.22f else 0.12f)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Filled.Add, contentDescription = null, tint = scheme.primary, modifier = Modifier.size(20.dp))
            }
            Text(
                stringResource(R.string.stationAlerts_addStation),
                style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                color = scheme.primary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun SuggestedStationRow(name: String, imageUri: String?, shape: Shape, onAdd: () -> Unit) {
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val addLabel = stringResource(R.string.stationAlerts_add)
    Surface(
        onClick = onAdd,
        shape = shape,
        color = statusCardContainer(),
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {
            role = Role.Button
            contentDescription = "$addLabel, $name"
        },
    ) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 60.dp).padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            StationAlertAvatar(imageUri, size = 38.dp)
            Text(
                name,
                style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                color = scheme.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            Row(
                Modifier
                    .clip(CircleShape)
                    .background(scheme.primary.tinted(if (colors.isDark) 0.22f else 0.12f))
                    .padding(horizontal = 12.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Icon(Icons.Filled.Add, contentDescription = null, tint = scheme.primary, modifier = Modifier.size(14.dp))
                Text(
                    addLabel,
                    style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                    color = scheme.primary,
                )
            }
        }
    }
}

@Composable
private fun SyncFailedBanner(onRetry: () -> Unit) {
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Surface(
        shape = StatusInsetShape,
        color = colors.destroy.tinted(if (colors.isDark) 0.16f else 0.08f),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Icon(Icons.Filled.Warning, contentDescription = null, tint = colors.destroy, modifier = Modifier.size(18.dp))
            Text(
                stringResource(R.string.stationAlerts_syncFailed),
                style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
                color = scheme.onSurface,
                modifier = Modifier.weight(1f),
            )
            TextButton(onClick = onRetry) {
                Text(
                    stringResource(R.string.common_tryAgain),
                    style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.buttonFont),
                    color = colors.link,
                )
            }
        }
    }
}

@Composable
private fun SyncOfflineBanner() {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Surface(
        shape = StatusInsetShape,
        color = statusCardContainer(),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            TintedIcon(R.drawable.symbol_wifi_off, scheme.onSurfaceVariant, 18.dp)
            Text(
                stringResource(R.string.stationAlerts_syncOffline),
                style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
                color = scheme.onSurfaceVariant,
                modifier = Modifier.weight(1f),
            )
        }
    }
}

// --- Sheet 1: Add Stations -------------------------------------------------------------------------------

/**
 * Modal bottom sheet for searching and toggling stations to follow, with a frozen "From your routes" quick-pick
 * group at the top so rows don't jump while tapping (iOS `AddStationsSheet`).
 */
@OptIn(ExperimentalMaterial3Api::class)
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
    // Freeze route stations when opening so toggling checks them in place without jumping between groups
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
    val routeIdSet = remember(routeStationIds) { routeStationIds.toSet() }
    val allSorted = remember(viewModel.stations, language) {
        val collator = Collator.getInstance(Locale.forLanguageTag(language.code))
        viewModel.stations.stations.sortedWith { a, b -> collator.compare(a.name(language), b.name(language)) }
    }
    val otherSorted = remember(allSorted, routeIdSet) { allSorted.filterNot { it.id in routeIdSet } }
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
                Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(bottom = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    stringResource(R.string.stationAlerts_selectStations),
                    style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.Bold).withSkin(skin.headingFont),
                    color = scheme.onSurface,
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = onDismiss) {
                    Text(
                        stringResource(R.string.common_done),
                        style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.buttonFont),
                        color = colors.link,
                    )
                }
            }

            OutlinedTextField(
                value = query,
                onValueChange = { query = it },
                singleLine = true,
                shape = RoundedCornerShape(16.dp),
                leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null, tint = scheme.onSurfaceVariant) },
                trailingIcon = if (query.isNotEmpty()) {
                    {
                        IconButton(onClick = { query = "" }, modifier = Modifier.size(48.dp)) {
                            Icon(Icons.Filled.Clear, contentDescription = stringResource(R.string.common_close), tint = scheme.onSurfaceVariant)
                        }
                    }
                } else {
                    null
                },
                placeholder = { Text(stringResource(R.string.selectStation_placeholder)) },
                colors = OutlinedTextFieldDefaults.colors(
                    focusedContainerColor = statusCardContainer(),
                    unfocusedContainerColor = statusCardContainer(),
                    unfocusedBorderColor = scheme.outlineVariant.copy(alpha = 0.6f),
                    focusedBorderColor = scheme.primary,
                ),
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
            )

            LazyColumn(
                Modifier.fillMaxSize(),
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                if (query.isNotBlank()) {
                    if (searchResults.isEmpty()) {
                        item(key = "empty-search") {
                            Column(
                                Modifier.fillMaxWidth().padding(vertical = 48.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Icon(Icons.Filled.Search, contentDescription = null, tint = scheme.onSurfaceVariant, modifier = Modifier.size(28.dp))
                                Text(
                                    stringResource(R.string.stationAlerts_noMatchingStations),
                                    style = MaterialTheme.typography.bodyLarge.withSkin(skin.labelFont),
                                    color = scheme.onSurfaceVariant,
                                )
                            }
                        }
                    } else {
                        itemsIndexed(searchResults, key = { _, s -> "search-${s.id}" }) { index, station ->
                            StationPickerRow(
                                name = station.name(language),
                                imageUri = station.imageUri,
                                selected = station.id in followed,
                                shape = statusGroupedItemShape(index, searchResults.size),
                                onToggle = { toggle(station.id) },
                            )
                        }
                    }
                } else {
                    if (routeStations.isNotEmpty()) {
                        item(key = "header-routes") {
                            PickerSectionHeader(stringResource(R.string.stationAlerts_fromYourRoutes))
                        }
                        itemsIndexed(routeStations, key = { _, s -> "route-${s.id}" }) { index, station ->
                            StationPickerRow(
                                name = station.name(language),
                                imageUri = station.imageUri,
                                selected = station.id in followed,
                                shape = statusGroupedItemShape(index, routeStations.size),
                                onToggle = { toggle(station.id) },
                            )
                        }
                        item(key = "spacer-sections") { Spacer(Modifier.height(14.dp)) }
                    }
                    item(key = "header-all") {
                        PickerSectionHeader(stringResource(R.string.stationAlerts_allStations))
                    }
                    itemsIndexed(otherSorted, key = { _, s -> "all-${s.id}" }) { index, station ->
                        StationPickerRow(
                            name = station.name(language),
                            imageUri = station.imageUri,
                            selected = station.id in followed,
                            shape = statusGroupedItemShape(index, otherSorted.size),
                            onToggle = { toggle(station.id) },
                        )
                    }
                }
                item(key = "nav-pad") { Spacer(Modifier.navigationBarsPadding().height(12.dp)) }
            }
        }
    }
}

@Composable
private fun PickerSectionHeader(title: String) {
    Text(
        title,
        style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(BetterRailTheme.skin.subheadingFont),
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 4.dp, vertical = 6.dp).semantics { heading() },
    )
}

@Composable
private fun StationPickerRow(
    name: String,
    imageUri: String?,
    selected: Boolean,
    shape: Shape,
    onToggle: () -> Unit,
) {
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Surface(
        onClick = onToggle,
        shape = shape,
        color = if (selected) scheme.primary.tinted(if (colors.isDark) 0.14f else 0.08f) else statusCardContainer(),
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {
            role = Role.Checkbox
            this.selected = selected
            contentDescription = name
        },
    ) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 58.dp).padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            StationAlertAvatar(imageUri, size = 38.dp)
            Text(
                name,
                style = MaterialTheme.typography.titleMedium.copy(
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                ).withSkin(skin.labelFont),
                color = scheme.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            Box(
                Modifier
                    .size(24.dp)
                    .clip(CircleShape)
                    .then(
                        if (selected) Modifier.background(scheme.primary)
                        else Modifier.border(1.5.dp, scheme.outlineVariant, CircleShape),
                    ),
                contentAlignment = Alignment.Center,
            ) {
                if (selected) {
                    Icon(Icons.Filled.Check, contentDescription = null, tint = scheme.onPrimary, modifier = Modifier.size(15.dp))
                }
            }
        }
    }
}

// --- Sheet 2: Station Alert Configuration ----------------------------------------------------------------

/**
 * Reusable modal bottom sheet for configuring a station's alerts (lines, days, link to station card, or turning off).
 * Opened from both the Notifications Hub and the Station Card (iOS `StationAlertSheet`).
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
    onDismiss: () -> Unit,
) {
    if (station == null) return
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val context = LocalContext.current
    val alert = actions.alert
    val lines = remember(stationId) { rail.alertLinesFor(stationId) }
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
                .padding(horizontal = 20.dp)
                .padding(bottom = 24.dp)
                .navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            // Header
            Row(
                Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                StationAlertAvatar(station.imageUri, size = 48.dp)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        station.name(texts.language),
                        style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.Bold).withSkin(skin.headingFont),
                        color = scheme.onSurface,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.semantics { heading() },
                    )
                    Text(
                        stringResource(R.string.stationAlerts_cardDescription),
                        style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
                        color = scheme.onSurfaceVariant,
                    )
                }
            }

            if (denied) {
                AlertsPausedBanner(
                    title = stringResource(R.string.stationAlerts_alertsPaused),
                    message = stringResource(R.string.stationAlerts_permissionDenied),
                    buttonLabel = stringResource(R.string.stationAlerts_openSettings),
                    onAction = { openNotificationSettings(context, Channels.STATION_ALERTS) },
                )
            }

            if (alert != null) {
                if (lines.size > 1) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(
                            stringResource(R.string.stationAlerts_linesHint),
                            style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
                            color = scheme.onSurfaceVariant,
                            modifier = Modifier.padding(horizontal = 4.dp).semantics { heading() },
                        )
                        Card(
                            shape = RoundedCornerShape(16.dp),
                            colors = CardDefaults.cardColors(containerColor = statusCardContainer()),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Column(Modifier.fillMaxWidth()) {
                                SheetAlertLineRow(
                                    label = stringResource(R.string.stationAlerts_allLines),
                                    color = null,
                                    selected = alert.lineIds == null,
                                    onClick = { if (alert.lineIds != null) actions.setLines(null) },
                                )
                                lines.forEachIndexed { index, line ->
                                    HorizontalDivider(
                                        modifier = Modifier.padding(start = if (index == 0) 16.dp else 32.dp),
                                        thickness = Dp.Hairline,
                                        color = colors.separator,
                                    )
                                    SheetAlertLineRow(
                                        label = line.name.forLanguage(texts.language),
                                        color = line.color,
                                        selected = alert.lineIds?.contains(line.id) == true,
                                        onClick = {
                                            actions.setLines(toggleChoice(alert.lineIds, line.id, lines.map { it.id }))
                                        },
                                    )
                                }
                            }
                        }
                    }
                }

                // Schedule section
                val saved = knownDayTypes(alert.dayTypes)
                val current = AlertDaySchedule.of(saved)
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        stringResource(R.string.stationAlerts_daysHint),
                        style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
                        color = scheme.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 4.dp).semantics { heading() },
                    )
                    Card(
                        shape = RoundedCornerShape(16.dp),
                        colors = CardDefaults.cardColors(containerColor = statusCardContainer()),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Column(
                            Modifier.fillMaxWidth().padding(14.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            val options = AlertDaySchedule.entries
                            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                                options.forEachIndexed { index, schedule ->
                                    SegmentedButton(
                                        selected = schedule == current,
                                        onClick = { if (schedule.dayTypes != saved) actions.setDays(schedule.dayTypes) },
                                        shape = SegmentedButtonDefaults.itemShape(index, options.size),
                                    ) {
                                        Text(
                                            when (schedule) {
                                                AlertDaySchedule.Always -> stringResource(R.string.stationAlerts_always)
                                                AlertDaySchedule.Weekday -> texts.dayTypeLabel(DayType.Weekday)
                                                AlertDaySchedule.Weekend -> texts.dayTypeLabel(DayType.Weekend)
                                            },
                                            style = skin.label(14f),
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                }
                            }
                            if (current == AlertDaySchedule.Weekday) {
                                Text(
                                    stringResource(R.string.stationAlerts_weekdayIncludesNight),
                                    style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
                                    color = scheme.onSurfaceVariant,
                                    modifier = Modifier.padding(horizontal = 2.dp),
                                )
                            }
                        }
                    }
                }

                if (onOpenStationCard != null) {
                    Surface(
                        onClick = onOpenStationCard,
                        shape = RoundedCornerShape(16.dp),
                        color = statusCardContainer(),
                        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) { role = Role.Button },
                    ) {
                        Row(
                            Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(horizontal = 16.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Icon(
                                painter = painterResource(R.drawable.symbol_train),
                                contentDescription = null,
                                tint = colors.link,
                                modifier = Modifier.size(20.dp),
                            )
                            Text(
                                stringResource(R.string.stationAlerts_openStationCard),
                                style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                                color = scheme.onSurface,
                                modifier = Modifier.weight(1f),
                            )
                            Icon(
                                Icons.AutoMirrored.Filled.KeyboardArrowRight,
                                contentDescription = null,
                                tint = scheme.onSurfaceVariant.copy(alpha = 0.7f),
                                modifier = Modifier.size(20.dp),
                            )
                        }
                    }
                }

                // Destructive turn-off button
                Surface(
                    onClick = {
                        actions.turnOff()
                        onDismiss()
                    },
                    shape = RoundedCornerShape(16.dp),
                    color = colors.destroy.tinted(if (colors.isDark) 0.16f else 0.09f),
                    modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) { role = Role.Button },
                ) {
                    Row(
                        Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.Center,
                    ) {
                        TintedIcon(R.drawable.symbol_notifications_off, colors.destroy, 18.dp)
                        Spacer(Modifier.width(8.dp))
                        Text(
                            stringResource(R.string.stationAlerts_turnOffStation),
                            style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.buttonFont),
                            color = colors.destroy,
                        )
                    }
                }
            } else {
                Button(
                    onClick = { actions.turnOn {} },
                    shape = CircleShape,
                    modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                ) {
                    Text(
                        stringResource(R.string.stationAlerts_toggle),
                        style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.buttonFont),
                    )
                }
            }
        }
    }
}

@Composable
private fun SheetAlertLineRow(label: String, color: String?, selected: Boolean, onClick: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val checkScale by animateFloatAsState(if (selected) 1f else 0.65f, label = "alertLineCheck")
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .selectable(selected = selected, role = Role.Checkbox, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (color != null) Box(Modifier.width(4.dp).height(20.dp).clip(CircleShape).background(parseHex(color)))
        Text(
            label,
            style = skin.label(15f, if (selected) FontWeight.SemiBold else FontWeight.Normal),
            color = scheme.onSurface,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Icon(
            Icons.Filled.Check,
            contentDescription = null,
            tint = scheme.primary,
            modifier = Modifier.size(20.dp).graphicsLayer {
                alpha = if (selected) 1f else 0f
                scaleX = checkScale
                scaleY = checkScale
            },
        )
    }
}

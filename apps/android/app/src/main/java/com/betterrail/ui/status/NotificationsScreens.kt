package com.betterrail.ui.status

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil3.compose.AsyncImage
import com.betterrail.R
import com.betterrail.data.prefs.DelayGuard
import com.betterrail.data.prefs.StationAlert
import com.betterrail.data.push.PushSyncStatus
import com.betterrail.data.stations.StationSearch
import com.betterrail.data.status.DEFAULT_GUARD_MINUTES
import com.betterrail.data.status.DelayGuardDraft
import com.betterrail.data.status.GUARD_MINUTES_OPTIONS
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.guardFor
import com.betterrail.data.status.knownDayTypes
import com.betterrail.data.status.toDraft
import com.betterrail.data.telemetry.Analytics
import com.betterrail.notifications.Channels
import com.betterrail.ui.components.PrimaryButton
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.settings.SettingsScaffold
import com.betterrail.ui.theme.BetterRailTheme

/** "All lines", or how many of them, and the days when not always, for a station's row. */
@Composable
private fun alertSummary(alert: StationAlert, texts: StatusTexts): String {
    val lineIds = alert.lineIds
    val lines = when {
        lineIds == null -> stringResource(R.string.stationAlerts_allLines)
        lineIds.size == 1 -> stringResource(R.string.stationAlerts_oneLine)
        else -> stringResource(R.string.stationAlerts_someLines, lineIds.size.toString())
    }
    val days = knownDayTypes(alert.dayTypes)?.joinToString(", ") { texts.dayTypeLabel(it) }
    return if (days.isNullOrEmpty()) lines else "$lines · $days"
}

/** "Train 407 · 09:08 · 10 min late": the train, when it leaves, and from how late the rider hears. */
@Composable
private fun guardSummary(guard: DelayGuard): String =
    "${stringResource(R.string.delayGuard_train, guard.trainNumber.toString(), guard.departureTime)} · ${stringResource(R.string.delayGuard_minutesLate, guard.thresholdMinutes.toString())}"

/**
 * The notifications page in the settings (RN notifications-setup-screen.tsx): the permission when it is still to be
 * given, the stations being followed (tap one to choose its lines and days), suggestions from the favourite routes,
 * the way to add more, and the trains watched for delays. Each row's edit button opens a menu of what can be changed.
 */
@Composable
fun NotificationsScreen(
    onBack: () -> Unit,
    onOpenStation: (String) -> Unit,
    onSelectStations: () -> Unit,
    onOpenGuard: (DelayGuardDraft) -> Unit,
    viewModel: NotificationsViewModel = hiltViewModel(),
) {
    val settings by viewModel.settings.collectAsStateWithLifecycle()
    val favorites by viewModel.favorites.collectAsStateWithLifecycle()
    val syncStatus by viewModel.syncStatus.collectAsStateWithLifecycle()
    val texts = rememberStatusTexts(viewModel.stations, viewModel.rail)
    val haptics = rememberHaptics()
    val context = LocalContext.current
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val app = rememberPushPermission(null, onGranted = viewModel::syncAll)
    // A muted channel of either feature, while the app's own permission is on
    val stationsChannel = rememberPushPermission(Channels.STATION_ALERTS)
    val guardsChannel = rememberPushPermission(Channels.DELAY_GUARD)
    val current = settings
    if (current == null) {
        SettingsScaffold(stringResource(R.string.stationAlerts_settingsTitle), onBack) {}
        return
    }
    val alerts = current.stationAlerts
    val guards = current.delayGuards
    val hasItems = alerts.isNotEmpty() || guards.isNotEmpty()
    val appAllowed = app.granted == true
    val syncFailed = PushSyncStatus.Failed in syncStatus.values
    val syncOffline = !syncFailed && PushSyncStatus.Offline in syncStatus.values

    val remove = { stationId: String ->
        haptics.perform(HapticFeedbackType.ContextClick)
        Analytics.track("station_alert_disabled", mapOf("stationId" to stationId, "source" to "settings"))
        viewModel.unfollowStation(stationId)
    }
    val add = { stationId: String ->
        haptics.perform(HapticFeedbackType.ContextClick)
        // Asked before the station is added, as the station card does
        app.ensure("favorites", R.string.stationAlerts_settingsTitle, R.string.stationAlerts_permissionDenied) { allowed ->
            if (allowed) {
                Analytics.track("station_alert_enabled", mapOf("stationId" to stationId, "source" to "favorites"))
                viewModel.followStation(stationId)
            }
        }
    }
    val removeGuard = { guard: DelayGuard ->
        haptics.perform(HapticFeedbackType.ContextClick)
        Analytics.track("delay_guard_disabled", mapOf("trainNumber" to guard.trainNumber.toString(), "source" to "settings"))
        viewModel.removeDelayGuard(guard.key)
    }
    // Stations of the favourite routes not followed yet, as suggestions
    val followed = alerts.map { it.stationId }.toSet()
    val suggested = favorites.flatMap { listOf(it.originId, it.destinationId) }.distinct().filter { it !in followed && viewModel.stations[it] != null }

    SettingsScaffold(stringResource(R.string.stationAlerts_settingsTitle), onBack) {
        Column(Modifier.animateContentSize(), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            val warning = !appAllowed && app.granted != null && hasItems
            Text(
                stringResource(
                    when {
                        appAllowed || app.granted == null -> R.string.stationAlerts_setupContent
                        hasItems -> R.string.stationAlerts_offWarning
                        else -> R.string.stationAlerts_requestPermission
                    },
                ),
                style = MaterialTheme.typography.bodyLarge.withSkin(skin.labelFont),
                color = if (warning) colors.destroy else scheme.onSurface,
            )
            if (app.granted == false) {
                PrimaryButton(stringResource(R.string.stationAlerts_enableNotifications), onClick = {
                    app.ensure("settings", R.string.stationAlerts_settingsTitle, R.string.stationAlerts_permissionDenied) {}
                })
            }
            if (appAllowed && syncFailed) {
                Text(
                    stringResource(R.string.stationAlerts_syncFailed),
                    style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                    color = colors.destroy,
                )
            }
            if (appAllowed && syncOffline) {
                Text(
                    stringResource(R.string.stationAlerts_syncOffline),
                    style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                    color = scheme.onSurfaceVariant,
                )
            }

            NotificationsSection(stringResource(R.string.stationAlerts_stations)) {
                if (appAllowed && stationsChannel.granted == false && alerts.isNotEmpty()) {
                    MutedNotice(R.string.stationAlerts_channelMuted) { openNotificationSettings(context, Channels.STATION_ALERTS) }
                }
                if (alerts.isEmpty()) {
                    Text(
                        stringResource(R.string.stationAlerts_noStations),
                        style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                        color = scheme.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }
                alerts.forEach { alert ->
                    val station = viewModel.stations[alert.stationId] ?: return@forEach
                    StationListItem(
                        title = station.name(texts.language),
                        subtitle = alertSummary(alert, texts),
                        imageUri = station.imageUri,
                        onSelect = { haptics.perform(HapticFeedbackType.ContextClick); onOpenStation(alert.stationId) },
                        actions = listOf(
                            RowAction(stringResource(R.string.stationAlerts_chooseLines)) { onOpenStation(alert.stationId) },
                            RowAction(stringResource(R.string.stationAlerts_remove), destructive = true) { remove(alert.stationId) },
                        ),
                    )
                }
                AddRow(stringResource(R.string.stationAlerts_selectStations), onSelectStations)
                if (alerts.isNotEmpty()) {
                    Text(
                        stringResource(R.string.stationAlerts_tapToChooseLines),
                        style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
                        color = scheme.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }
            }

            if (suggested.isNotEmpty()) {
                NotificationsSection(stringResource(R.string.stationAlerts_fromFavorites)) {
                    suggested.forEach { stationId ->
                        val station = viewModel.stations[stationId] ?: return@forEach
                        StationListItem(station.name(texts.language), imageUri = station.imageUri, onSelect = { add(stationId) })
                    }
                }
            }

            NotificationsSection(stringResource(R.string.delayGuard_settingsTitle)) {
                if (appAllowed && guardsChannel.granted == false && guards.isNotEmpty()) {
                    MutedNotice(R.string.delayGuard_channelMuted) { openNotificationSettings(context, Channels.DELAY_GUARD) }
                }
                if (guards.isEmpty()) {
                    Text(
                        stringResource(R.string.delayGuard_noGuards),
                        style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                        color = scheme.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }
                guards.forEach { guard ->
                    val origin = viewModel.stations[guard.originStationId]
                    StationListItem(
                        title = "${origin?.name(texts.language) ?: guard.originStationId}\n${stringResource(R.string.common_toStationName, texts.stationName(guard.destinationStationId))}",
                        titleLines = 2,
                        subtitle = guardSummary(guard),
                        imageUri = origin?.imageUri,
                        onSelect = { haptics.perform(HapticFeedbackType.ContextClick); onOpenGuard(guard.toDraft()) },
                        actions = listOf(
                            RowAction(stringResource(R.string.delayGuard_changeThreshold)) { onOpenGuard(guard.toDraft()) },
                            RowAction(stringResource(R.string.stationAlerts_remove), destructive = true) { removeGuard(guard) },
                        ),
                    )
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
}

@Composable
private fun NotificationsSection(title: String, content: @Composable () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(
            title,
            style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
            color = scheme.onSurfaceVariant,
            modifier = Modifier.padding(horizontal = 4.dp).semantics { heading() },
        )
        content()
    }
}

/** A feature's own notifications are muted in the device settings: say so, with the way there. */
@Composable
private fun MutedNotice(text: Int, onClick: () -> Unit) {
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Surface(
        onClick = onClick,
        shape = StatusInsetShape,
        color = colors.destroy.tinted(if (colors.isDark) 0.16f else 0.10f),
        border = BorderStroke(1.dp, colors.destroy.copy(alpha = 0.35f)),
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) { role = Role.Button },
    ) {
        Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(stringResource(text), style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont), color = scheme.onSurface)
            Text(
                stringResource(R.string.stationAlerts_openSettings),
                style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                color = colors.link,
            )
        }
    }
}

/** The way to add stations: a row among the rows, with a plus where a station's photo would be. */
@Composable
private fun AddRow(label: String, onClick: () -> Unit) {
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Surface(
        onClick = onClick,
        shape = RoundedCornerShape(18.dp),
        color = statusCardContainer(),
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) { role = Role.Button },
    ) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 64.dp).padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Box(
                Modifier.size(PHOTO).clip(CircleShape).background(scheme.primary.tinted(if (colors.isDark) 0.20f else 0.12f)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Filled.Add, contentDescription = null, tint = scheme.primary)
            }
            Text(
                label,
                style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                color = colors.link,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

internal class RowAction(val title: String, val destructive: Boolean = false, val onClick: () -> Unit)

private val PHOTO = 48.dp

/**
 * A station row (RN station-list-item.tsx): its photo (checked when selected), its name, what it is set to, and an
 * edit button beside it opening a menu of what can be changed. The button sits beside the row's own clickable, so a
 * screen reader reaches both.
 */
@Composable
internal fun StationListItem(
    title: String,
    subtitle: String? = null,
    imageUri: String?,
    selected: Boolean? = null,
    titleLines: Int = 1,
    actions: List<RowAction> = emptyList(),
    onSelect: () -> Unit,
) {
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    var menu by remember { mutableStateOf(false) }
    val spoken = listOfNotNull(title.replace('\n', ' '), subtitle).joinToString(", ")
    Surface(
        shape = RoundedCornerShape(18.dp),
        color = statusCardContainer(),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 64.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Row(
                Modifier
                    .weight(1f)
                    .clickable(role = if (selected == null) Role.Button else Role.Checkbox, onClick = onSelect)
                    .semantics(mergeDescendants = true) { contentDescription = spoken }
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Box(Modifier.size(PHOTO), contentAlignment = Alignment.Center) {
                    val picked = selected == true
                    val photoModifier = Modifier
                        .size(PHOTO)
                        .clip(CircleShape)
                        .then(if (picked) Modifier.border(2.5.dp, scheme.primary, CircleShape).blur(6.dp) else Modifier)
                    if (imageUri != null) {
                        AsyncImage(imageUri, null, contentScale = ContentScale.Crop, modifier = photoModifier)
                    } else {
                        Box(photoModifier.background(statusPillContainer()))
                    }
                    if (picked) {
                        Box(Modifier.size(PHOTO).clip(CircleShape).background(scheme.primary.copy(alpha = 0.35f)))
                        Icon(Icons.Filled.Check, contentDescription = null, tint = Color.White, modifier = Modifier.size(24.dp))
                    }
                }
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        title,
                        style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                        color = scheme.onSurface,
                        maxLines = titleLines,
                        overflow = TextOverflow.Ellipsis,
                    )
                    subtitle?.let {
                        Text(
                            it,
                            style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
                            color = scheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
            if (actions.isNotEmpty()) {
                Box(Modifier.padding(end = 4.dp)) {
                    IconButton(onClick = { menu = true }, modifier = Modifier.size(48.dp)) {
                        Box(
                            Modifier.size(36.dp).clip(CircleShape).background(statusPillContainer()),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(
                                Icons.Filled.Edit,
                                contentDescription = stringResource(R.string.stationAlerts_edit),
                                tint = scheme.onSurfaceVariant,
                                modifier = Modifier.size(18.dp),
                            )
                        }
                    }
                    DropdownMenu(
                        expanded = menu,
                        onDismissRequest = { menu = false },
                        shape = RoundedCornerShape(16.dp),
                        containerColor = scheme.surfaceContainer,
                    ) {
                        actions.forEach { action ->
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        action.title,
                                        style = MaterialTheme.typography.bodyLarge.withSkin(skin.labelFont),
                                        color = if (action.destructive) colors.destroy else scheme.onSurface,
                                    )
                                },
                                onClick = { menu = false; action.onClick() },
                            )
                        }
                    }
                }
            }
        }
    }
}

/** Every station, searchable, each toggling whether it is followed (RN notifications-select-stations-screen.tsx). */
@Composable
fun NotificationsStationsScreen(onBack: () -> Unit, viewModel: NotificationsViewModel = hiltViewModel()) {
    val settings by viewModel.settings.collectAsStateWithLifecycle()
    val haptics = rememberHaptics()
    val language = currentLanguage()
    val permission = rememberPushPermission(Channels.STATION_ALERTS, onGranted = viewModel::syncAll)
    var query by rememberSaveable { mutableStateOf("") }
    val search = remember(viewModel.stations) { StationSearch(viewModel.stations.stations) }
    val shown = remember(query, search) { search.search(query) }
    val followed = settings?.stationAlerts.orEmpty().map { it.stationId }.toSet()
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin

    val toggle = { stationId: String ->
        haptics.perform(HapticFeedbackType.ContextClick)
        if (stationId in followed) {
            Analytics.track("station_alert_disabled", mapOf("stationId" to stationId, "source" to "select_stations"))
            viewModel.unfollowStation(stationId)
        } else {
            // Asked before the first station is added, as the station card does
            permission.ensure("select_stations", R.string.stationAlerts_settingsTitle, R.string.stationAlerts_permissionDenied) { allowed ->
                if (allowed) {
                    Analytics.track("station_alert_enabled", mapOf("stationId" to stationId, "source" to "select_stations"))
                    viewModel.followStation(stationId)
                }
            }
        }
    }

    StatusScaffold(
        title = stringResource(R.string.stationAlerts_selectStations),
        onBack = onBack,
        actions = {
            TextButton(onClick = onBack, modifier = Modifier.padding(end = 4.dp).heightIn(min = 48.dp)) {
                Text(
                    "${stringResource(R.string.common_done)} (${followed.size})",
                    style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.buttonFont),
                    color = colors.link,
                )
            }
        },
    ) { modifier ->
        Column(modifier) {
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
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            )
            LazyColumn(
                Modifier.fillMaxSize(),
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                items(shown, key = { it.id }) { station ->
                    StationListItem(station.name(language), imageUri = station.imageUri, selected = station.id in followed, onSelect = { toggle(station.id) })
                }
                item { Spacer(Modifier.navigationBarsPadding()) }
            }
        }
    }
}

/**
 * One station's notifications, from the settings (RN station-alert-edit-screen.tsx): the switch, which of its lines
 * and which days count, and a way on to its card.
 */
@Composable
fun NotificationsStationScreen(stationId: String, onBack: () -> Unit, onOpenCard: (String) -> Unit, viewModel: NotificationsViewModel = hiltViewModel()) {
    val settings by viewModel.settings.collectAsStateWithLifecycle()
    val texts = rememberStatusTexts(viewModel.stations, viewModel.rail)
    val haptics = rememberHaptics()
    val station = viewModel.stations[stationId] ?: return
    val actions = rememberStationAlert(stationId, "settings", settings?.stationAlerts.orEmpty(), viewModel)
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    SettingsScaffold(station.name(texts.language), onBack) {
        Column(verticalArrangement = Arrangement.spacedBy(20.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                station.imageUri?.let {
                    AsyncImage(it, null, contentScale = ContentScale.Crop, modifier = Modifier.size(64.dp).clip(CircleShape))
                }
                Text(
                    station.name(texts.language),
                    style = MaterialTheme.typography.headlineSmall.withSkin(skin.headingFont),
                    color = scheme.onSurface,
                    modifier = Modifier.semantics { heading() },
                )
            }
            StationAlertsCard(stationId, actions, viewModel.rail, texts)
            Surface(
                onClick = { haptics.perform(HapticFeedbackType.ContextClick); onOpenCard(stationId) },
                shape = StatusCardShape,
                color = statusCardContainer(),
                modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) { role = Role.Button },
            ) {
                ListItem(
                    modifier = Modifier.heightIn(min = 56.dp),
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    headlineContent = {
                        Text(
                            stringResource(R.string.stationAlerts_openStationCard),
                            style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                            color = colors.link,
                        )
                    },
                    trailingContent = {
                        Icon(
                            Icons.AutoMirrored.Filled.KeyboardArrowRight,
                            contentDescription = null,
                            tint = scheme.onSurfaceVariant.copy(alpha = 0.7f),
                            modifier = Modifier.size(20.dp),
                        )
                    },
                )
            }
        }
    }
}

/**
 * Delay Notifications for a train (RN delay-guard-screen.tsx): the train the rider boards, from how many minutes late
 * they want to hear, and the reminder that a delay can shrink again. Saving keeps the guard in the settings; the
 * server watches the train from then on. [page] in the settings, whose title bar already names it; else a sheet.
 */
@Composable
fun DelayGuardContent(draft: DelayGuardDraft, page: Boolean, onDone: () -> Unit, viewModel: NotificationsViewModel = hiltViewModel()) {
    val settings by viewModel.settings.collectAsStateWithLifecycle()
    val texts = rememberStatusTexts(viewModel.stations, viewModel.rail)
    val haptics = rememberHaptics()
    val context = LocalContext.current
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val existing = settings?.delayGuards?.guardFor(draft.trainNumber, draft.originStationId)
    // The saved threshold once the settings are read, unless the rider has picked one since
    var picked by rememberSaveable { mutableIntStateOf(0) }
    val minutes = picked.takeIf { it > 0 } ?: existing?.thresholdMinutes ?: draft.thresholdMinutes ?: DEFAULT_GUARD_MINUTES
    val permission = rememberPushPermission(Channels.DELAY_GUARD, onGranted = viewModel::syncAll)
    val notificationsOff = permission.granted == false

    val save = {
        permission.ensure("delay_guard", R.string.delayGuard_title, R.string.delayGuard_permissionDenied) { allowed ->
            if (allowed) {
                haptics.perform(HapticFeedbackType.Confirm)
                Analytics.track(
                    if (existing != null) "delay_guard_updated" else "delay_guard_enabled",
                    mapOf("trainNumber" to draft.trainNumber.toString(), "minutes" to minutes.toString()),
                )
                viewModel.setDelayGuard(draft.guard(minutes))
                onDone()
            }
        }
    }
    val remove = {
        haptics.perform(HapticFeedbackType.ContextClick)
        Analytics.track("delay_guard_disabled", mapOf("trainNumber" to draft.trainNumber.toString()))
        viewModel.removeDelayGuard(draft.key)
        onDone()
    }

    Column(verticalArrangement = Arrangement.spacedBy(20.dp)) {
        if (!page) {
            Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Box(
                    Modifier.size(56.dp).clip(CircleShape).background(scheme.primary.tinted(if (colors.isDark) 0.22f else 0.12f)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Filled.Notifications, contentDescription = null, tint = scheme.primary, modifier = Modifier.size(28.dp))
                }
                Text(
                    stringResource(R.string.delayGuard_title),
                    style = MaterialTheme.typography.headlineSmall.withSkin(skin.headingFont),
                    color = scheme.onSurface,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.semantics { heading() },
                )
            }
        }
        Text(
            stringResource(R.string.delayGuard_intro),
            style = MaterialTheme.typography.bodyLarge.withSkin(skin.labelFont),
            color = scheme.onSurfaceVariant,
            textAlign = if (page) TextAlign.Start else TextAlign.Center,
            modifier = Modifier.fillMaxWidth(),
        )

        Card(
            shape = StatusCardShape,
            colors = CardDefaults.cardColors(containerColor = statusCardContainer()),
            modifier = Modifier.fillMaxWidth(),
        ) {
            Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    stringResource(R.string.delayGuard_train, draft.trainNumber.toString(), draft.departureTime),
                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold).withSkin(skin.labelFont),
                    color = scheme.onSurface,
                )
                Text(
                    stringResource(R.string.delayGuard_fromTo, texts.stationName(draft.originStationId), texts.stationName(draft.destinationStationId)),
                    style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                    color = scheme.onSurfaceVariant,
                )
                if (existing != null && !notificationsOff) {
                    Text(
                        stringResource(R.string.delayGuard_on),
                        style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                        color = levelInk(ServiceStatusLevel.GoodService),
                        modifier = Modifier.padding(top = 4.dp),
                    )
                }
                if (existing != null && notificationsOff) {
                    Surface(
                        onClick = { openNotificationSettings(context, Channels.DELAY_GUARD) },
                        shape = StatusInsetShape,
                        color = colors.destroy.tinted(if (colors.isDark) 0.16f else 0.10f),
                        modifier = Modifier.fillMaxWidth().padding(top = 8.dp),
                    ) {
                        Column(Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(stringResource(R.string.delayGuard_onButOff), style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont), color = colors.destroy)
                            Text(
                                stringResource(R.string.stationAlerts_openSettings),
                                style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                                color = colors.link,
                            )
                        }
                    }
                }
            }
        }

        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                stringResource(R.string.delayGuard_notifyFrom),
                style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                color = scheme.onSurface,
            )
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                GUARD_MINUTES_OPTIONS.forEach { option ->
                    val selected = option == minutes
                    FilterChip(
                        selected = selected,
                        onClick = { haptics.perform(HapticFeedbackType.SegmentTick); picked = option },
                        shape = RoundedCornerShape(12.dp),
                        label = {
                            Text(
                                stringResource(R.string.delayGuard_minutes, option.toString()),
                                style = MaterialTheme.typography.labelLarge.withSkin(skin.labelFont),
                            )
                        },
                        colors = FilterChipDefaults.filterChipColors(
                            containerColor = statusCardContainer(),
                            labelColor = scheme.onSurface,
                            selectedContainerColor = scheme.primary,
                            selectedLabelColor = scheme.onPrimary,
                        ),
                        border = FilterChipDefaults.filterChipBorder(
                            enabled = true,
                            selected = selected,
                            borderColor = scheme.outlineVariant.copy(alpha = 0.7f),
                            selectedBorderColor = Color.Transparent,
                        ),
                    )
                }
            }
        }

        Card(
            shape = StatusInsetShape,
            colors = CardDefaults.cardColors(containerColor = statusCardContainer()),
            modifier = Modifier.fillMaxWidth(),
        ) {
            Row(Modifier.fillMaxWidth().padding(14.dp), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.Top) {
                Icon(Icons.Filled.Info, contentDescription = null, tint = scheme.onSurfaceVariant, modifier = Modifier.padding(top = 1.dp).size(18.dp))
                Text(
                    stringResource(R.string.delayGuard_reminder),
                    style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
                    color = scheme.onSurfaceVariant,
                )
            }
        }

        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            PrimaryButton(stringResource(if (existing != null) R.string.delayGuard_update else R.string.delayGuard_save), onClick = save)
            if (existing != null) {
                OutlinedButton(
                    onClick = remove,
                    border = BorderStroke(1.dp, colors.destroy.copy(alpha = 0.45f)),
                    modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp),
                ) {
                    Text(
                        stringResource(R.string.delayGuard_remove),
                        style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.buttonFont),
                        color = colors.destroy,
                    )
                }
            }
        }
    }
}

/** A watched train's Delay Notifications, as a page in the settings. */
@Composable
fun DelayGuardScreen(draft: DelayGuardDraft, onBack: () -> Unit) {
    SettingsScaffold(stringResource(R.string.delayGuard_title), onBack) {
        DelayGuardContent(draft, page = true, onDone = onBack)
    }
}

/** Delay Notifications as a sheet over a route: the same form, under its own title. */
@Composable
fun DelayGuardSheetContent(draft: DelayGuardDraft, onDone: () -> Unit) {
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 24.dp).navigationBarsPadding()) {
        DelayGuardContent(draft, page = false, onDone = onDone)
        Spacer(Modifier.height(8.dp))
    }
}

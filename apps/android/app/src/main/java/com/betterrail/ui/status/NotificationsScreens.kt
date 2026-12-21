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
import androidx.compose.material.icons.outlined.Delete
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
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.vector.rememberVectorPainter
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
import com.betterrail.data.prefs.StationAlert
import com.betterrail.data.push.PushSyncStatus
import com.betterrail.data.stations.StationSearch
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.knownDayTypes
import com.betterrail.data.telemetry.Analytics
import com.betterrail.notifications.Channels
import com.betterrail.ui.components.PrimaryButton
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.settings.SettingsScaffold
import com.betterrail.ui.theme.BetterRailTheme
import java.text.Collator
import java.util.Locale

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

/**
 * The notifications page in the settings (RN notifications-setup-screen.tsx): the permission when it is still to be
 * given, the stations being followed (tap one to choose its lines and days), suggestions from the favourite routes,
 * and the way to add more. Each row's edit button opens a menu of what can be changed. (iOS has no Delay Notifications,
 * and neither does this app.)
 */
@Composable
fun NotificationsScreen(
    onBack: () -> Unit,
    onOpenStation: (String) -> Unit,
    onSelectStations: () -> Unit,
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
    // The station alerts' channel muted, while the app's own permission is on
    val stationsChannel = rememberPushPermission(Channels.STATION_ALERTS, onGranted = viewModel::syncAll)
    val current = settings
    if (current == null) {
        SettingsScaffold(stringResource(R.string.stationAlerts_settingsTitle), onBack) {}
        return
    }
    val alerts = current.stationAlerts
    val hasItems = alerts.isNotEmpty()
    val appAllowed = app.granted == true
    val syncFailed = PushSyncStatus.Failed in syncStatus.values
    val syncOffline = !syncFailed && PushSyncStatus.Offline in syncStatus.values

    val remove = { stationId: String ->
        haptics.perform(HapticFeedbackType.ContextClick)
        Analytics.track("station_alert_disabled", mapOf("stationId" to stationId, "source" to "settings"))
        viewModel.unfollowStation(stationId)
    }
    val limit = rememberStationLimit()
    val add = add@{ stationId: String ->
        haptics.perform(HapticFeedbackType.ContextClick)
        if (!limit.allows(alerts, stationId)) return@add
        // Asked before the station is added, as the station card and the picker do: a muted station channel counts as refused
        stationsChannel.ensure("favorites", R.string.stationAlerts_settingsTitle, R.string.stationAlerts_permissionDenied) { allowed ->
            if (allowed) {
                Analytics.track("station_alert_enabled", mapOf("stationId" to stationId, "source" to "favorites"))
                viewModel.followStation(stationId)
            }
        }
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
                        // The RN warning also names trains, from the Delay Notifications the native apps dropped
                        hasItems -> R.string.stationAlerts_offWarningStations
                        else -> R.string.stationAlerts_requestPermission
                    },
                ),
                style = MaterialTheme.typography.bodyLarge.withSkin(skin.labelFont),
                color = if (warning) colors.destroy else scheme.onSurface,
            )
            if (app.granted == false) {
                // As on iOS: once refused for good, only the settings can turn them on
                if (app.canAsk) {
                    PrimaryButton(stringResource(R.string.stationAlerts_enableNotifications), onClick = {
                        app.ensure("settings", R.string.stationAlerts_settingsTitle, R.string.stationAlerts_permissionDenied) {}
                    })
                } else {
                    PrimaryButton(stringResource(R.string.stationAlerts_openSettings), onClick = { openNotificationSettings(context, null) })
                }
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
                            RowAction(stringResource(R.string.stationAlerts_chooseLines), painterResource(R.drawable.symbol_train)) {
                                onOpenStation(alert.stationId)
                            },
                            RowAction(stringResource(R.string.stationAlerts_remove), rememberVectorPainter(Icons.Outlined.Delete), destructive = true) {
                                remove(alert.stationId)
                            },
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

internal class RowAction(val title: String, val icon: Painter? = null, val destructive: Boolean = false, val onClick: () -> Unit)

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
                            val tint = if (action.destructive) colors.destroy else scheme.onSurface
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        action.title,
                                        style = MaterialTheme.typography.bodyLarge.withSkin(skin.labelFont),
                                        color = tint,
                                    )
                                },
                                leadingIcon = action.icon?.let { icon -> { Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(20.dp)) } },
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
    // Every station by name, or the ones the search finds (iOS)
    val shown = remember(query, search, language) {
        if (query.isBlank()) {
            val collator = Collator.getInstance(Locale.forLanguageTag(language.code))
            viewModel.stations.stations.sortedWith { a, b -> collator.compare(a.name(language), b.name(language)) }
        } else {
            search.search(query)
        }
    }
    val followed = settings?.stationAlerts.orEmpty().map { it.stationId }.toSet()
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin

    val limit = rememberStationLimit()
    val toggle = { stationId: String ->
        haptics.perform(HapticFeedbackType.ContextClick)
        if (stationId in followed) {
            Analytics.track("station_alert_disabled", mapOf("stationId" to stationId, "source" to "select_stations"))
            viewModel.unfollowStation(stationId)
        } else if (limit.allows(settings?.stationAlerts.orEmpty(), stationId)) {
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
                // The photo's place is kept, as on iOS, with a plain disc where a station has none
                val photo = Modifier.size(52.dp).clip(CircleShape)
                station.imageUri?.let { AsyncImage(it, null, contentScale = ContentScale.Crop, modifier = photo) }
                    ?: Box(photo.background(statusPillContainer()))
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

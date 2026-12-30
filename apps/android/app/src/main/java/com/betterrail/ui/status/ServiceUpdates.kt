package com.betterrail.ui.status

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.R
import com.betterrail.data.status.RailLine
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.ServiceUpdate
import com.betterrail.data.status.ServiceUpdateStatus
import com.betterrail.data.status.lines
import com.betterrail.data.telemetry.Analytics
import com.betterrail.ui.ExternalActions
import com.betterrail.ui.map.LocalMapLayout
import com.betterrail.ui.map.MapCredit
import com.betterrail.ui.map.MapInsets
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme

// Every change Israel Railways announced, in force or still to come: the Updates half of the service status (iOS
// ServiceUpdates.swift).

/** The two halves of the service status: how the lines are running, and what was announced. */
internal enum class StatusTab { Lines, Updates }

@Composable
internal fun StatusTabPicker(selected: StatusTab, onSelect: (StatusTab) -> Unit) {
    val skin = BetterRailTheme.skin
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
        StatusTab.entries.forEachIndexed { index, tab ->
            SegmentedButton(
                selected = tab == selected,
                onClick = { onSelect(tab) },
                shape = SegmentedButtonDefaults.itemShape(index, StatusTab.entries.size),
            ) {
                Text(
                    stringResource(if (tab == StatusTab.Lines) R.string.serviceStatus_updates_tabLines else R.string.serviceStatus_updates_tab),
                    style = MaterialTheme.typography.labelLarge.withSkin(skin.labelFont),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/** The announced changes: those in force, then those to come by date, a card each group. A tap on a change opens its page. */
@Composable
internal fun ServiceUpdatesList(updates: List<ServiceUpdate>, rail: RailLines, texts: StatusTexts, onOpen: (String) -> Unit) {
    if (updates.isEmpty()) {
        NoServiceUpdates()
        return
    }
    val (current, upcoming) = updates.partition { it.status == ServiceUpdateStatus.Current }
    listOf(R.string.serviceStatus_updates_now to current, R.string.serviceStatus_updates_planned to upcoming).forEach { (title, group) ->
        if (group.isNotEmpty()) StatusSection(stringResource(title)) { ServiceUpdateRows(group, rail, texts, onOpen) }
    }
    AnnouncedFootnote()
}

@Composable
private fun NoServiceUpdates() {
    Text(
        stringResource(R.string.serviceStatus_updates_empty),
        style = MaterialTheme.typography.bodyLarge.withSkin(BetterRailTheme.skin.labelFont),
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        textAlign = TextAlign.Center,
        modifier = Modifier.fillMaxWidth().padding(top = 16.dp),
    )
}

/** Whose word it is */
@Composable
private fun AnnouncedFootnote() {
    Text(
        stringResource(R.string.serviceStatus_announced),
        style = MaterialTheme.typography.bodySmall.withSkin(BetterRailTheme.skin.labelFont),
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp),
    )
}

/** Changes in a card, a row each: here on the list of all of them, and on a station's card. */
@Composable
internal fun ServiceUpdateRows(updates: List<ServiceUpdate>, rail: RailLines, texts: StatusTexts, onOpen: (String) -> Unit) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        updates.forEachIndexed { index, update ->
            ServiceUpdateRow(update, rail, texts, statusGroupedItemShape(index, updates.size)) { onOpen(update.id) }
        }
    }
}

/** A change: what, when, on which lines, why, and in short what it means. */
@Composable
private fun ServiceUpdateRow(update: ServiceUpdate, rail: RailLines, texts: StatusTexts, shape: Shape, onClick: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Surface(
        onClick = onClick,
        shape = shape,
        color = statusCardContainer(),
        modifier = Modifier.fillMaxWidth().ignoreSlides().semantics(mergeDescendants = true) { role = Role.Button },
    ) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    texts.localizedText(update.title),
                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                    color = scheme.onSurface,
                )
                DatesAndReason(update, update.lines(rail), texts, MaterialTheme.typography.bodyMedium)
                Text(
                    texts.localizedText(update.summary),
                    style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                    color = scheme.onSurface,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 2.dp),
                )
            }
            RowChevron()
        }
    }
}

@Composable
private fun RowChevron() {
    Icon(
        Icons.AutoMirrored.Filled.KeyboardArrowRight,
        contentDescription = null,
        tint = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.size(20.dp),
    )
}

/** When a change is, with the colours of its [lines], and why */
@Composable
private fun DatesAndReason(update: ServiceUpdate, lines: List<RailLine>, texts: StatusTexts, style: TextStyle) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        texts.updateDates(update)?.let { dates ->
            Text(
                dates,
                style = style.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                color = scheme.onSurfaceVariant,
                modifier = Modifier.weight(1f, fill = false),
            )
        }
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) { lines.forEach { LineDot(it) } }
    }
    texts.updateReason(update)?.let { reason ->
        Text(reason, style = style.withSkin(skin.labelFont), color = scheme.onSurfaceVariant)
    }
}

/**
 * A change's page: what its row says and the rest of it: where it is on the map, the specifics, its lines, which open, and
 * Israel Railways' own page (iOS ServiceUpdatePanel).
 */
@Composable
fun ServiceUpdateScreen(
    updateId: String,
    onBack: () -> Unit,
    onSelectLine: (String) -> Unit,
    viewModel: ServiceStatusViewModel = hiltViewModel(),
) {
    val state by viewModel.status.collectAsStateWithLifecycle()
    val rail by viewModel.rail.collectAsStateWithLifecycle()
    val texts = rememberStatusTexts(viewModel.stations, rail)
    val haptics = rememberHaptics()
    val live = state.data?.updates?.firstOrNull { it.id == updateId }
    // As it last was: a change that is over or taken down stays to be read while its page is open
    var last by remember(updateId) { mutableStateOf(live) }
    LaunchedEffect(live) { if (live != null) last = live }
    val update = live ?: last
    StatusScaffold(title = stringResource(R.string.serviceStatus_updates_tab), onBack = onBack) { modifier ->
        Column(
            modifier
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(top = 8.dp, bottom = 28.dp)
                .navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            when {
                update != null -> UpdateContent(update, rail, texts, viewModel) { lineId ->
                    haptics.perform(HapticFeedbackType.ContextClick)
                    Analytics.track("service_status_line_pressed", mapOf("lineId" to lineId, "source" to "update"))
                    onSelectLine(lineId)
                }
                state.data != null -> NoServiceUpdates()
                state.error != null && !state.isFetching -> StatusError(onRetry = viewModel::refresh)
                else -> Box(Modifier.fillMaxWidth().padding(top = 48.dp), contentAlignment = Alignment.Center) {
                    LoadingIndicator(Modifier.size(56.dp), color = MaterialTheme.colorScheme.primary)
                }
            }
        }
    }
}

@Composable
private fun UpdateContent(update: ServiceUpdate, rail: RailLines, texts: StatusTexts, viewModel: ServiceStatusViewModel, onSelectLine: (String) -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    // The lines this build knows
    val lines = remember(update, rail) { update.lines(rail) }
    Column(Modifier.fillMaxWidth().padding(horizontal = 4.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(
            texts.localizedText(update.title),
            style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.Bold).withSkin(skin.headingFont),
            color = scheme.onSurface,
            modifier = Modifier.padding(bottom = 6.dp).semantics { heading() },
        )
        DatesAndReason(update, lines, texts, MaterialTheme.typography.bodyLarge)
        Text(
            texts.localizedText(update.summary),
            style = MaterialTheme.typography.bodyLarge.withSkin(skin.labelFont),
            color = scheme.onSurface,
            modifier = Modifier.padding(top = 10.dp),
        )
    }
    // The map beside the card of the map layout shows it already
    if (lines.isNotEmpty() && LocalMapLayout.current == null) UpdateMap(update, lines, viewModel)
    if (update.details.isNotEmpty()) UpdateDetails(update, texts)
    if (lines.isNotEmpty()) {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            lines.forEachIndexed { index, line -> UpdateLineRow(line, texts, statusGroupedItemShape(index, lines.size)) { onSelectLine(line.id) } }
        }
    }
    update.link?.let { MoreInfo(it) }
    AnnouncedFootnote()
}

private val UPDATE_MAP_HEIGHT = 300.dp

/**
 * Where a change is, in a box on its page as a disruption has ([DisruptionMap]): its [lines] side by side as they run while
 * it lasts, in grey where they don't, with the stations trains turn back at and the closed ones named. A picture, not a
 * control: a finger on it scrolls the page (iOS UpdateMap.swift).
 */
@Composable
private fun UpdateMap(update: ServiceUpdate, lines: List<RailLine>, viewModel: ServiceStatusViewModel) {
    val lineIds = remember(lines) { lines.map { it.id } }
    val creditRoom = with(LocalDensity.current) { 16.dp.roundToPx() }
    Box(
        Modifier
            .fillMaxWidth()
            .height(UPDATE_MAP_HEIGHT)
            .clip(StatusInsetShape)
            .background(if (BetterRailTheme.colors.isDark) Color(0xFF1C1C1E) else Color(0xFFE9E7E2)),
    ) {
        ServiceStatusMap(
            lineIds = lineIds,
            trainNumber = null,
            update = update,
            stationId = null,
            viewModel = viewModel,
            insets = remember(creditRoom) { MapInsets(bottom = creditRoom) },
            onTap = {},
            modifier = Modifier.fillMaxSize(),
            fadesIn = true,
            interactive = false,
        )
        // Over the map, whose view would keep the touches from the page
        Box(Modifier.matchParentSize().pointerInput(Unit) {})
        MapCredit(Modifier.align(Alignment.BottomStart).padding(8.dp))
    }
}

@Composable
private fun UpdateDetails(update: ServiceUpdate, texts: StatusTexts) {
    val style = MaterialTheme.typography.bodyLarge.withSkin(BetterRailTheme.skin.labelFont)
    val ink = MaterialTheme.colorScheme.onSurface
    Surface(shape = StatusCardShape, color = statusCardContainer(), modifier = Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            update.details.forEach { point ->
                Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("•", style = style, color = ink, modifier = Modifier.clearAndSetSemantics {})
                    Text(texts.localizedText(point), style = style, color = ink, modifier = Modifier.weight(1f))
                }
            }
        }
    }
}

/** A line whose trains change, by colour and name. A tap opens its page. */
@Composable
private fun UpdateLineRow(line: RailLine, texts: StatusTexts, shape: Shape, onClick: () -> Unit) {
    Surface(
        onClick = onClick,
        shape = shape,
        color = statusCardContainer(),
        modifier = Modifier.fillMaxWidth().ignoreSlides().semantics(mergeDescendants = true) { role = Role.Button },
    ) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(horizontal = 16.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            LineDot(line, size = 10.dp)
            Text(
                line.name.forLanguage(texts.language),
                style = MaterialTheme.typography.bodyLarge.withSkin(BetterRailTheme.skin.labelFont),
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier.weight(1f),
            )
            RowChevron()
        }
    }
}

@Composable
private fun MoreInfo(link: String) {
    val context = LocalContext.current
    Row(
        Modifier
            .heightIn(min = 44.dp)
            .clickable(role = Role.Button) { ExternalActions.openLink(context, link) }
            .padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            stringResource(R.string.serviceStatus_moreInfo),
            style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(BetterRailTheme.skin.buttonFont),
            color = BetterRailTheme.colors.link,
        )
        ArrowOutward(BetterRailTheme.colors.link, Modifier.size(13.dp))
    }
}

@Composable
private fun LineDot(line: RailLine, size: Dp = 8.dp) {
    Box(Modifier.size(size).clip(CircleShape).background(parseHex(line.color)))
}

/**
 * A change in force that no line can show ("delays across the network"), above the lines. A tap opens its
 * page.
 */
@Composable
internal fun ProminentUpdateCard(update: ServiceUpdate, texts: StatusTexts, onOpen: () -> Unit) {
    val skin = BetterRailTheme.skin
    val ink = levelInk(ServiceStatusLevel.MinorDelays)
    val tint: Color = levelColor(ServiceStatusLevel.MinorDelays).tinted(if (BetterRailTheme.colors.isDark) 0.2f else 0.09f)
    Surface(
        onClick = onOpen,
        shape = StatusCardShape,
        color = tint.compositeOver(statusCardContainer()),
        modifier = Modifier.fillMaxWidth().ignoreSlides().semantics(mergeDescendants = true) { role = Role.Button },
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(Icons.Filled.Warning, contentDescription = null, tint = ink, modifier = Modifier.size(17.dp))
                Text(
                    texts.localizedText(update.title),
                    style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold).withSkin(skin.labelFont),
                    color = ink,
                )
            }
            texts.updateReason(update)?.let { reason ->
                Text(
                    reason,
                    style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            Text(
                texts.localizedText(update.summary),
                style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                color = MaterialTheme.colorScheme.onSurface,
            )
        }
    }
}

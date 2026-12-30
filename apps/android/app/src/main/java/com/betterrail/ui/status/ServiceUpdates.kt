package com.betterrail.ui.status

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.betterrail.R
import com.betterrail.data.status.RailLine
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.ServiceUpdate
import com.betterrail.data.status.ServiceUpdateStatus
import com.betterrail.data.status.lines
import com.betterrail.ui.ExternalActions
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

/**
 * The announced changes: those in force, then those to come by date, a card each group. A tap on a change opens its
 * specifics in place, and closes the one that was open, [openId].
 */
@Composable
internal fun ServiceUpdatesList(updates: List<ServiceUpdate>, openId: String?, rail: RailLines, texts: StatusTexts, onOpen: (String?) -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    if (updates.isEmpty()) {
        Text(
            stringResource(R.string.serviceStatus_updates_empty),
            style = MaterialTheme.typography.bodyLarge.withSkin(skin.labelFont),
            color = scheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth().padding(top = 16.dp),
        )
        return
    }
    val (current, upcoming) = updates.partition { it.status == ServiceUpdateStatus.Current }
    listOf(R.string.serviceStatus_updates_now to current, R.string.serviceStatus_updates_planned to upcoming).forEach { (title, group) ->
        if (group.isEmpty()) return@forEach
        StatusSection(stringResource(title)) {
            group.forEachIndexed { index, update ->
                ServiceUpdateRow(update, update.id == openId, rail, texts, statusGroupedItemShape(index, group.size)) {
                    onOpen(update.id.takeIf { it != openId })
                }
            }
        }
    }
    Text(
        stringResource(R.string.serviceStatus_announced),
        style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
        color = scheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp),
    )
}

/**
 * A change: what, when, on which lines, why, and in short what it means; opened, also the specifics, the lines by name and
 * Israel Railways' page.
 */
@Composable
private fun ServiceUpdateRow(update: ServiceUpdate, open: Boolean, rail: RailLines, texts: StatusTexts, shape: Shape, onToggle: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    // The lines this build knows
    val lines = update.lines(rail)
    val opens = update.details.isNotEmpty() || lines.isNotEmpty() || update.link != null
    val chevronRotation by animateFloatAsState(targetValue = if (open) 180f else 0f, label = "serviceUpdateChevron")

    Surface(shape = shape, color = statusCardContainer(), modifier = Modifier.fillMaxWidth()) {
        Column {
            Row(
                Modifier
                    .fillMaxWidth()
                    .then(if (opens) Modifier.ignoreSlides().clickable(role = Role.Button, onClick = onToggle) else Modifier)
                    .semantics(mergeDescendants = true) {
                        if (opens) {
                            role = Role.Button
                            if (open) collapse { onToggle(); true } else expand { onToggle(); true }
                        }
                    }
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        texts.localizedText(update.title),
                        style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                        color = scheme.onSurface,
                    )
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        texts.updateDates(update)?.let { dates ->
                            Text(
                                dates,
                                style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                                color = scheme.onSurfaceVariant,
                                modifier = Modifier.weight(1f, fill = false),
                            )
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) { lines.forEach { LineDot(it) } }
                    }
                    texts.updateReason(update)?.let { reason ->
                        Text(
                            reason,
                            style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                            color = scheme.onSurfaceVariant,
                        )
                    }
                    Text(
                        texts.localizedText(update.summary),
                        style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                        color = scheme.onSurface,
                        modifier = Modifier.padding(top = 2.dp),
                    )
                }
                if (opens) {
                    Icon(
                        Icons.Filled.KeyboardArrowDown,
                        contentDescription = null,
                        tint = scheme.onSurfaceVariant,
                        modifier = Modifier.padding(top = 2.dp).size(20.dp).graphicsLayer { rotationZ = chevronRotation },
                    )
                }
            }
            AnimatedVisibility(visible = open && opens, enter = expandVertically() + fadeIn(), exit = shrinkVertically() + fadeOut()) {
                Specifics(update, lines, texts)
            }
        }
    }
}

@Composable
private fun Specifics(update: ServiceUpdate, lines: List<RailLine>, texts: StatusTexts) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val context = LocalContext.current
    val style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont)
    Column(
        Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, bottom = 12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        update.details.forEach { point ->
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("•", style = style, color = scheme.onSurface, modifier = Modifier.clearAndSetSemantics {})
                Text(texts.localizedText(point), style = style, color = scheme.onSurface, modifier = Modifier.weight(1f))
            }
        }
        if (lines.isNotEmpty()) {
            FlowRow(
                Modifier.padding(top = 4.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                lines.forEach { line ->
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        LineDot(line)
                        Text(line.name.forLanguage(texts.language), style = style, color = scheme.onSurfaceVariant)
                    }
                }
            }
        }
        update.link?.let { link ->
            Row(
                Modifier
                    .heightIn(min = 44.dp)
                    .clickable(role = Role.Button) { ExternalActions.openLink(context, link) },
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    stringResource(R.string.serviceStatus_moreInfo),
                    style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.buttonFont),
                    color = BetterRailTheme.colors.link,
                )
                ArrowOutward(BetterRailTheme.colors.link, Modifier.size(13.dp))
            }
        }
    }
}

@Composable
private fun LineDot(line: RailLine) {
    Box(Modifier.size(8.dp).clip(CircleShape).background(parseHex(line.color)))
}

/**
 * A change in force that no line can show ("delays across the network"), above the lines. A tap opens it among the
 * updates.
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

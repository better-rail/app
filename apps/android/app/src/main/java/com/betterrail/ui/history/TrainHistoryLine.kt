package com.betterrail.ui.history

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.R
import com.betterrail.data.history.TrainHistoryKey
import com.betterrail.data.routes.Train
import com.betterrail.data.time.DateFormatting
import com.betterrail.ui.theme.BetterRailTheme

/**
 * When [train] usually arrives, or that it was cancelled every time, under the station where the rider gets off; a tap
 * opens how it did day by day. Nothing until a few days were recorded.
 */
@Composable
internal fun TrainHistoryLine(train: Train, twelveHour: Boolean, onOpen: (TrainHistoryKey) -> Unit, viewModel: TrainHistoryViewModel = hiltViewModel()) {
    val key = TrainHistoryKey(train)
    val history by remember(key) { viewModel.history(key) }.collectAsStateWithLifecycle(null)
    val shown = history?.takeIf { it.counted >= 2 } ?: return
    val usual = shown.usualDelay
    val due = shown.arrival
    val text = when {
        shown.onlyCancelled -> stringResource(R.string.history_onlyCancelled)
        usual == null || due == null -> return
        // From its usual timetable, which today's may differ from
        usual == 0 && train.arrivalTime.toLocalTime() == due -> stringResource(R.string.history_usuallyOnTime)
        else -> stringResource(R.string.history_usually, DateFormatting.time(train.arrivalTime.with(due).plusMinutes(usual.toLong()), twelveHour))
    }
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    // The station row's columns and colour, as one block with it
    Row(
        Modifier
            .fillMaxWidth()
            .background(colors.secondaryBackground)
            .clickable(role = Role.Button) { onOpen(key) }
            .testTag("route-details-history")
            .heightIn(min = 48.dp)
            .padding(start = 32.dp, end = 8.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Spacer(Modifier.weight(0.4f))
        Spacer(Modifier.width(42.5.dp))
        Row(Modifier.weight(1f).padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(
                text,
                style = skin.label(14f),
                color = colors.text,
                modifier = Modifier.weight(1f),
            )
            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null, tint = colors.label, modifier = Modifier.size(20.dp))
        }
    }
}

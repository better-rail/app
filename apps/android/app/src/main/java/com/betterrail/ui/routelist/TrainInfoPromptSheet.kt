package com.betterrail.ui.routelist

import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.ui.Modifier
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.betterrail.R
import com.betterrail.data.telemetry.Analytics
import com.betterrail.ui.components.PrimaryButton
import com.betterrail.ui.components.RouteCard
import com.betterrail.ui.settings.previewRoute
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.formSheet
import kotlinx.coroutines.launch

/** Asks once whether route cards should show the platform and train number (train-info-prompt-screen.tsx). */
@Composable
fun TrainInfoPromptSheet(showHeader: Boolean, onSelect: (Boolean) -> Unit, onDismiss: () -> Unit) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    val current by rememberUpdatedState(showHeader)
    // "Completed" on any dismissal, with the final choice: it counts riders who keep the preselected default
    DisposableEffect(Unit) {
        Analytics.track("train_info_prompt_shown")
        onDispose { Analytics.track("train_info_prompt_completed", mapOf("show_train_info" to current)) }
    }
    val select = { value: Boolean ->
        Analytics.track(if (value) "route_card_header_enabled" else "route_card_header_disabled", mapOf("source" to "prompt"))
        Analytics.setUserProperty("route_card_header_enabled", value.toString())
        onSelect(value)
    }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState, containerColor = BetterRailTheme.colors.formSheet) {
        // Scrolls when a large font or landscape leaves too little room
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(top = 4.dp, bottom = 20.dp).navigationBarsPadding()) {
            Text(stringResource(R.string.routes_trainInfoPromptTitle), style = skin.heading(24f), color = colors.text, modifier = Modifier.padding(bottom = 8.dp))
            Text(stringResource(R.string.routes_trainInfoPromptDescription), style = skin.label(14f), color = colors.text, modifier = Modifier.padding(bottom = 16.dp).alpha(0.8f))
            PromptOption(stringResource(R.string.routes_trainInfoPromptDefault), header = false, selected = !showHeader) { select(false) }
            PromptOption(stringResource(R.string.routes_trainInfoPromptShow), header = true, selected = showHeader) { select(true) }
            PrimaryButton(
                stringResource(R.string.common_done),
                onClick = { scope.launch { sheetState.hide() }.invokeOnCompletion { onDismiss() } },
                modifier = Modifier.padding(top = 8.dp),
            )
            Text(
                stringResource(R.string.routes_trainInfoPromptFootnote),
                style = skin.label(15f),
                color = colors.label,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth().padding(top = 12.dp),
            )
        }
    }
}

@Composable
private fun PromptOption(label: String, header: Boolean, selected: Boolean, onClick: () -> Unit) {
    val colors = BetterRailTheme.colors
    val shape = RoundedCornerShape(14.dp)
    Column(
        Modifier
            .fillMaxWidth()
            .padding(bottom = 12.dp)
            .border(2.dp, if (selected) colors.primary else colors.separator, shape)
            .clickable(role = Role.RadioButton, onClick = onClick)
            .padding(12.dp),
    ) {
        Text(
            label,
            style = BetterRailTheme.skin.label(16f, if (selected) FontWeight.Bold else FontWeight.Medium),
            color = if (selected) colors.accentText else colors.text,
            modifier = Modifier.padding(bottom = 8.dp),
        )
        // Display only: the whole option takes the tap
        RouteCard(route = previewRoute(), showHeader = header, hideSlowTrains = false, isPast = false, onClick = null)
    }
}

package com.betterrail.ui.routelist

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.betterrail.R
import com.betterrail.ui.components.SettingRow
import com.betterrail.ui.components.SettingsGroup
import com.betterrail.ui.components.SettingsGroupTitle
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.formSheet

private val changeOptions = listOf(
    R.string.routes_changesNoLimit to null,
    R.string.routes_changesDirectOnly to 0,
    R.string.routes_changesUpToOne to 1,
)

/** Route filters: hide slow trains and limit the changes (filter-screen.tsx). */
@Composable
fun FilterSheet(
    hideSlowTrains: Boolean,
    maxChanges: Int?,
    onHideSlowTrains: (Boolean) -> Unit,
    onMaxChanges: (Int?) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = BetterRailTheme.colors
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = BetterRailTheme.colors.formSheet) {
        // Scrolls where it's taller than the screen: a phone in landscape
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(top = 4.dp, bottom = 24.dp).navigationBarsPadding()) {
            Text(
                stringResource(R.string.routes_filter),
                style = BetterRailTheme.skin.heading(24f, FontWeight.Bold),
                color = colors.text,
                modifier = Modifier.padding(bottom = 8.dp),
            )
            SettingsGroup {
                SettingRow(stringResource(R.string.routes_hideSlowTrains), toggle = hideSlowTrains, onToggle = onHideSlowTrains)
            }
            Text(
                stringResource(R.string.routes_slowTrainsDescription),
                style = BetterRailTheme.skin.label(14f),
                color = colors.text,
                modifier = Modifier.padding(horizontal = 8.dp).padding(top = 0.dp, bottom = 24.dp).alpha(0.8f),
            )
            SettingsGroupTitle(stringResource(R.string.routes_changesFilterTitle))
            SettingsGroup {
                changeOptions.forEach { (label, value) ->
                    SettingRow(stringResource(label), selected = maxChanges == value, onClick = { onMaxChanges(value) })
                }
            }
        }
    }
}

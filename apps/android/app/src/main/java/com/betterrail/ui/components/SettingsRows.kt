package com.betterrail.ui.components

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.RadioButton
import androidx.compose.material3.RadioButtonDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.betterrail.R
import com.betterrail.ui.theme.BetterRailTheme

private val GroupShape = RoundedCornerShape(10.dp)

/** A rounded group of setting rows (settings-styles.tsx). */
@Composable
fun SettingsGroup(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column(
        modifier
            .fillMaxWidth()
            .padding(bottom = 16.dp)
            .shadow(1.dp, GroupShape)
            .clip(GroupShape)
            .background(BetterRailTheme.colors.secondaryBackground),
        content = content,
    )
}

@Composable
fun SettingsGroupTitle(text: String) {
    Text(
        text,
        style = BetterRailTheme.skin.subheading(16f, FontWeight.SemiBold),
        color = BetterRailTheme.colors.label,
        modifier = Modifier.padding(start = 12.dp, bottom = 4.dp),
    )
}

@Composable
fun SettingsDivider() {
    val colors = BetterRailTheme.colors
    Box(Modifier.fillMaxWidth().height(1.dp).background(if (colors.isDark) colors.inputPlaceholderBackground else colors.background))
}

/** One row: an optional emoji or radio button, the title, and a chevron or switch at the end. */
@Composable
fun SettingRow(
    title: String,
    modifier: Modifier = Modifier,
    icon: String? = null,
    chevron: Boolean = false,
    externalLink: Boolean = false,
    /** A single-choice option: a leading radio button, picked when true */
    selected: Boolean? = null,
    toggle: Boolean? = null,
    onToggle: ((Boolean) -> Unit)? = null,
    accessory: (@Composable () -> Unit)? = null,
    onClick: (() -> Unit)? = null,
) {
    val colors = BetterRailTheme.colors
    val rowModifier = when {
        toggle != null && onToggle != null -> Modifier.toggleable(toggle, role = Role.Switch, onValueChange = onToggle)
        selected != null && onClick != null -> Modifier.selectable(selected, role = Role.RadioButton, onClick = onClick)
        onClick != null -> Modifier.clickable(onClick = onClick)
        else -> Modifier
    }
    Row(
        modifier.fillMaxWidth().heightIn(min = 56.dp).then(rowModifier).padding(horizontal = 12.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) Text(icon, style = BetterRailTheme.skin.label(18f))
        if (selected != null) {
            RadioButton(
                selected = selected,
                onClick = null,
                colors = RadioButtonDefaults.colors(selectedColor = colors.primary, unselectedColor = colors.label),
            )
        }
        Text(
            title,
            style = BetterRailTheme.skin.label(16.5f),
            color = colors.text,
            modifier = Modifier.weight(1f).padding(start = 8.dp, end = 8.dp),
        )
        accessory?.invoke()
        if (externalLink) TintedIcon(R.drawable.symbol_open_in_new, colors.dim.copy(alpha = 0.6f), 20.dp)
        if (chevron) TintedIcon(Icons.AutoMirrored.Filled.KeyboardArrowRight, colors.dim.copy(alpha = 0.6f), 24.dp)
        if (toggle != null) {
            Switch(
                checked = toggle,
                onCheckedChange = null,
                colors = SwitchDefaults.colors(checkedTrackColor = colors.primary, checkedThumbColor = colors.whiteText),
            )
        }
    }
}

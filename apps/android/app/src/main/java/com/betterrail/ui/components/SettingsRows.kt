package com.betterrail.ui.components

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
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.LayoutDirection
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

/** One row: an optional emoji, the title, and a chevron, checkmark or switch at the end. */
@Composable
fun SettingRow(
    title: String,
    modifier: Modifier = Modifier,
    icon: String? = null,
    chevron: Boolean = false,
    externalLink: Boolean = false,
    checkmark: Boolean = false,
    toggle: Boolean? = null,
    onToggle: ((Boolean) -> Unit)? = null,
    accessory: (@Composable () -> Unit)? = null,
    onClick: (() -> Unit)? = null,
) {
    val colors = BetterRailTheme.colors
    val rowModifier = when {
        toggle != null && onToggle != null -> Modifier.toggleable(toggle, role = Role.Switch, onValueChange = onToggle)
        onClick != null -> Modifier.clickable(onClick = onClick).semantics { if (checkmark) selected = true }
        else -> Modifier
    }
    Row(
        modifier.fillMaxWidth().heightIn(min = 56.dp).then(rowModifier).padding(horizontal = 12.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) Text(icon, style = BetterRailTheme.skin.label(18f))
        Text(
            title,
            style = BetterRailTheme.skin.label(16.5f),
            color = colors.text,
            modifier = Modifier.weight(1f).padding(start = 8.dp, end = 8.dp),
        )
        accessory?.invoke()
        if (externalLink) {
            val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
            TintedIcon(R.drawable.ic_external_link, colors.dim.copy(alpha = 0.45f), 19.5.dp, Modifier.padding(end = 4.dp).rotate(if (rtl) 0f else 90f))
        }
        if (chevron) {
            val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
            TintedIcon(R.drawable.ic_chevron, colors.dim.copy(alpha = 0.6f), 8.dp, Modifier.rotate(if (rtl) 0f else 180f).padding(end = 0.dp), height = 16.dp)
        }
        if (checkmark) TintedIcon(R.drawable.ic_checkmark, colors.accentText, 19.5.dp)
        if (toggle != null) {
            Switch(
                checked = toggle,
                onCheckedChange = null,
                colors = SwitchDefaults.colors(checkedTrackColor = colors.primary, checkedThumbColor = colors.whiteText),
            )
        }
    }
}

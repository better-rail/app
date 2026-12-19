package com.betterrail.ui.components

import androidx.annotation.DrawableRes
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import com.betterrail.ui.theme.BetterRailTheme

/** Amber highlight shared by the active-filter header button and menu badge (matches iOS `Palette.orange`). */
val FilterActiveAmber = Color(0xFFFBA928)

private val FloatingMenuShape = RoundedCornerShape(20.dp)
private val FloatingMenuItemShape = RoundedCornerShape(14.dp)

@Immutable
data class FloatingMenuColors(
    val container: Color,
    val border: Color,
    val iconTint: Color,
)

/** Lifted, accent-tinted surface and border shared by floating pills and header dropdown menus. */
@Composable
fun rememberFloatingMenuColors(): FloatingMenuColors {
    val colors = BetterRailTheme.colors
    return FloatingMenuColors(
        container = if (colors.isDark) {
            lerp(colors.inputPlaceholderBackground, colors.primary, 0.18f)
        } else {
            lerp(colors.secondaryBackground, colors.primary, 0.06f)
        },
        border = if (colors.isDark) {
            lerp(colors.separator, colors.primary, 0.35f)
        } else {
            lerp(colors.separator, colors.primary, 0.2f)
        },
        iconTint = if (colors.isDark) colors.primaryLighter else colors.primary,
    )
}

/**
 * Floating rounded dropdown menu for header and strip actions, sharing the lifted surface, border,
 * and icon styling of the route-card long-press pill.
 */
@Composable
fun FloatingDropdownMenu(
    expanded: Boolean,
    onDismissRequest: () -> Unit,
    modifier: Modifier = Modifier,
    offset: DpOffset = DpOffset(0.dp, 4.dp),
    content: @Composable ColumnScope.() -> Unit,
) {
    val style = rememberFloatingMenuColors()
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismissRequest,
        modifier = modifier.widthIn(min = 200.dp, max = 300.dp),
        offset = offset,
        shape = FloatingMenuShape,
        containerColor = style.container,
        shadowElevation = 10.dp,
        border = BorderStroke(1.dp, style.border),
    ) {
        Column(
            modifier = Modifier.padding(horizontal = 6.dp),
            verticalArrangement = Arrangement.spacedBy(2.dp),
            content = content,
        )
    }
}

/** One action row inside [FloatingDropdownMenu], with concentric rounded press highlight, leading icon, and optional badge. */
@Composable
fun FloatingMenuItem(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    @DrawableRes iconRes: Int? = null,
    iconTint: Color? = null,
    badge: String? = null,
    badgeColor: Color = FilterActiveAmber,
    enabled: Boolean = true,
) {
    val colors = BetterRailTheme.colors
    val style = rememberFloatingMenuColors()
    val resolvedTint = iconTint ?: style.iconTint
    Row(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clip(FloatingMenuItemShape)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .alpha(if (enabled) 1f else 0.4f)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        when {
            icon != null -> Icon(icon, contentDescription = null, tint = resolvedTint, modifier = Modifier.size(20.dp))
            iconRes != null -> TintedIcon(iconRes, resolvedTint, 20.dp)
        }
        Text(
            text = label,
            style = BetterRailTheme.skin.label(15f, FontWeight.Medium),
            color = colors.text,
            modifier = Modifier.weight(1f),
        )
        if (badge != null) {
            Box(
                modifier = Modifier
                    .defaultMinSize(minWidth = 22.dp, minHeight = 22.dp)
                    .background(badgeColor, CircleShape)
                    .padding(horizontal = 6.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = badge,
                    style = BetterRailTheme.skin.label(12f, FontWeight.Bold),
                    color = Color.Black,
                    maxLines = 1,
                    softWrap = false,
                )
            }
        }
    }
}

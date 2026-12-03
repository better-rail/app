package com.betterrail.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ButtonShapes
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.geometry.Offset
import coil3.compose.AsyncImage
import com.betterrail.R
import com.betterrail.ui.theme.BetterRailTheme

/** Field labels above the planner's inputs ("fieldLabel" preset). */
@Composable
fun FieldLabel(text: String, modifier: Modifier = Modifier) {
    Text(
        text = text,
        style = BetterRailTheme.skin.label(13f),
        color = BetterRailTheme.colors.label,
        modifier = modifier.fillMaxWidth(),
    )
}

/** Station card height by screen height, as `getCardHeight` in station-card.tsx. */
@Composable
fun stationCardHeight(): Dp {
    val h = screenHeightDp()
    return when {
        h > 900 -> 190.dp
        h > 780 -> 178.5.dp
        h > 730 -> 157.5.dp
        h > 600 -> 135.dp
        else -> 120.dp
    }
}

private val StationCardShape = RoundedCornerShape(6.dp)

/** The planner's photo card for a station; empty, photo-less and photo variants like the RN card. */
@Composable
fun StationCard(
    name: String?,
    imageUri: String?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    loading: Boolean = false,
    badges: List<String> = emptyList(),
) {
    val colors = BetterRailTheme.colors
    val height = stationCardHeight()
    Box(
        modifier = modifier
            .fillMaxWidth()
            .height(height)
            .pressScale(onClick)
            .shadow(3.dp, StationCardShape)
            .clip(StationCardShape)
            .background(colors.inputPlaceholderBackground)
            .semantics(mergeDescendants = true) {
                role = Role.Button
                if (name != null) contentDescription = (listOf(name) + badges).joinToString(", ")
            },
    ) {
        if (name == null) {
            Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
                TintedIcon(R.drawable.ic_railway_station, colors.dim, 48.dp, Modifier.padding(bottom = 8.dp))
                Text(stringResource(R.string.plan_selectStation), color = colors.dim, style = BetterRailTheme.skin.label(16f))
            }
            return@Box
        }
        if (imageUri != null) {
            AsyncImage(model = imageUri, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
            Box(
                Modifier.fillMaxSize().background(
                    Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.05f), Color.Black.copy(alpha = if (colors.isDark) 0.75f else 0.65f))),
                ),
            )
        } else {
            Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(listOf(Color(0xFFF6EAE3), Color(0xFFFFD9C2)))))
            Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.05f), Color.Black.copy(alpha = 0.3f)))))
        }
        if (badges.isNotEmpty()) {
            Column(
                Modifier.align(Alignment.TopEnd).padding(8.dp),
                horizontalAlignment = Alignment.End,
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                badges.forEach { badge ->
                    Text(
                        badge,
                        color = Color.Black,
                        style = TextStyle(fontWeight = FontWeight.SemiBold),
                        fontSize = BetterRailTheme.skin.label(13f).fontSize,
                        modifier = Modifier
                            .shadow(2.dp, CircleShape)
                            .background(Color.White.copy(alpha = 0.92f), CircleShape)
                            .padding(horizontal = 8.dp, vertical = 3.dp),
                    )
                }
            }
        }
        Text(
            text = name,
            color = Color.White,
            style = BetterRailTheme.skin.heading(22f).copy(shadow = Shadow(Color.Black, Offset(0f, 2f), 6f)),
            modifier = Modifier.align(Alignment.BottomStart).padding(start = 12.dp, bottom = 8.dp, end = 12.dp),
        )
        if (loading) {
            Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.45f)), contentAlignment = Alignment.Center) {
                LoadingIndicator(color = Color.White)
            }
        }
    }
}

/** The round swap button between the planner's cards. */
@Composable
fun ChangeDirectionButton(
    onClick: (() -> Unit)?,
    modifier: Modifier = Modifier,
    contentDescription: String? = null,
) {
    val h = screenHeightDp()
    val (button, icon) = when {
        h > 900 -> 75.dp to 37.dp
        h > 730 -> 70.dp to 35.dp
        else -> 62.5.dp to 32.5.dp
    }
    Surface(
        onClick = onClick ?: {},
        enabled = onClick != null,
        shape = CircleShape,
        color = BetterRailTheme.colors.secondary,
        shadowElevation = 2.dp,
        modifier = modifier.size(button).semantics { if (contentDescription != null) this.contentDescription = contentDescription },
    ) {
        Box(contentAlignment = Alignment.Center) {
            TintedIcon(R.drawable.ic_up_down_arrow, Color.White, icon + 2.5.dp)
        }
    }
}

/** Looks like an input, yet simply a pressable that displays the value. */
@Composable
fun DummyInput(
    value: String,
    isPlaceholder: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    end: @Composable RowScope.() -> Unit = {},
) {
    val colors = BetterRailTheme.colors
    Surface(
        onClick = onClick,
        shape = RoundedCornerShape(6.dp),
        color = colors.inputBackground,
        shadowElevation = 1.dp,
        modifier = modifier.fillMaxWidth(),
    ) {
        Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
            Text(
                value,
                style = BetterRailTheme.skin.label(16f, FontWeight.Medium),
                color = if (isPlaceholder) colors.dim else colors.text,
                modifier = Modifier.weight(1f),
            )
            end()
        }
    }
}

/** The app's filled button; tapping it while disabled calls `onDisabledClick`, as the RN button does. */
@Composable
fun PrimaryButton(
    title: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    onDisabledClick: (() -> Unit)? = null,
    small: Boolean = false,
    containerColor: Color = BetterRailTheme.colors.primary,
    contentColor: Color = BetterRailTheme.colors.whiteText,
) {
    val colors = BetterRailTheme.colors
    val shape = RoundedCornerShape(6.dp)
    Button(
        onClick = { if (enabled) onClick() else onDisabledClick?.invoke() },
        shapes = ButtonShapes(shape = shape, pressedShape = RoundedCornerShape(14.dp)),
        colors = ButtonDefaults.buttonColors(
            containerColor = if (enabled) containerColor else colors.disabled,
            contentColor = contentColor,
        ),
        contentPadding = if (small) ButtonDefaults.ContentPadding else ButtonDefaults.ContentPadding,
        modifier = modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = if (small) 40.dp else 55.dp),
    ) {
        Text(
            title,
            style = BetterRailTheme.skin.button(if (small) 14f else 18f, if (small) FontWeight.Normal else FontWeight.Bold),
            textAlign = TextAlign.Center,
        )
    }
}

package com.betterrail.ui.components

import androidx.annotation.DrawableRes
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Image
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.interaction.PressInteraction
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.platform.LocalViewConfiguration
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.runtime.setValue

/**
 * `react-native-touchable-scale`: the element shrinks while pressed and springs back, without a ripple. With
 * [holdRipple] it doesn't shrink; a press held past the long-press timeout feeds the ripple the caller draws instead.
 */
@Composable
fun Modifier.pressScale(
    onClick: (() -> Unit)?,
    onLongClick: (() -> Unit)? = null,
    activeScale: Float = 0.95f,
    enabled: Boolean = true,
    holdRipple: MutableInteractionSource? = null,
): Modifier = this.then(
    if (onClick == null && onLongClick == null) {
        Modifier
    } else {
        Modifier.pressScaleImpl(onClick ?: {}, onLongClick, activeScale, enabled, holdRipple)
    },
)

@Composable
private fun Modifier.pressScaleImpl(
    onClick: () -> Unit,
    onLongClick: (() -> Unit)?,
    activeScale: Float,
    enabled: Boolean,
    holdRipple: MutableInteractionSource?,
): Modifier {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    if (holdRipple != null) {
        val timeout = LocalViewConfiguration.current.longPressTimeoutMillis
        LaunchedEffect(interaction, holdRipple, timeout) {
            var pending: Job? = null
            var shown: PressInteraction.Press? = null
            interaction.interactions.collect { event ->
                when (event) {
                    is PressInteraction.Press -> pending = launch {
                        delay(timeout)
                        shown = PressInteraction.Press(event.pressPosition).also { holdRipple.emit(it) }
                    }
                    is PressInteraction.Release, is PressInteraction.Cancel -> {
                        pending?.cancel()
                        shown?.let { holdRipple.emit(PressInteraction.Release(it)) }
                        shown = null
                    }
                }
            }
        }
    }
    val scale by animateFloatAsState(
        targetValue = if (pressed && holdRipple == null) activeScale else 1f,
        animationSpec = spring(dampingRatio = 0.55f, stiffness = 600f),
        label = "pressScale",
    )
    return this
        .graphicsLayer { scaleX = scale; scaleY = scale }
        .combinedClickable(
            interactionSource = interaction,
            indication = null,
            enabled = enabled,
            onLongClick = onLongClick,
            onClick = onClick,
        )
}

/** The RN app's PNG glyphs, tinted like `tintColor`. */
@Composable
fun TintedIcon(
    @DrawableRes res: Int,
    tint: Color?,
    size: Dp,
    modifier: Modifier = Modifier,
    height: Dp = size,
    contentDescription: String? = null,
    mirrorInRtl: Boolean = false,
) {
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    Image(
        painter = painterResource(res),
        contentDescription = contentDescription,
        colorFilter = tint?.let { ColorFilter.tint(it) },
        modifier = modifier
            .size(size, height)
            .then(if (mirrorInRtl && rtl) Modifier.scale(-1f, 1f) else Modifier),
    )
}

/** Screen height in dp, which the RN app uses to size station cards and the swap button. */
@Composable
fun screenHeightDp(): Float {
    val info = LocalWindowInfo.current
    val density = LocalDensity.current
    return with(density) { info.containerSize.height.toDp().value }
}

/** The app-wide snackbar for confirmations and errors (RN used Burnt toasts / Alerts). */
val LocalSnackbarHostState = androidx.compose.runtime.staticCompositionLocalOf { androidx.compose.material3.SnackbarHostState() }

/** Where the last press landed, so a long-press menu opens under the finger. */
class PressPosition {
    var offset by androidx.compose.runtime.mutableStateOf(androidx.compose.ui.geometry.Offset.Zero)
    var size by androidx.compose.runtime.mutableStateOf(androidx.compose.ui.unit.IntSize.Zero)
}

fun Modifier.trackPress(position: PressPosition): Modifier = this
    .onSizeChanged { position.size = it }
    .pointerInput(position) {
        awaitEachGesture {
            position.offset = awaitFirstDown(requireUnconsumed = false).position
        }
    }

/** DropdownMenu offset (from the anchor's bottom-start) that puts the menu at the press. */
@Composable
fun PressPosition.menuOffset(): androidx.compose.ui.unit.DpOffset {
    val density = LocalDensity.current
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    return with(density) {
        val x = if (rtl) size.width - offset.x else offset.x
        androidx.compose.ui.unit.DpOffset(x.toDp(), (offset.y - size.height).toDp())
    }
}

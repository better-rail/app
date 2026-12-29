package com.betterrail.ui.components

import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.annotation.DrawableRes
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Image
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.interaction.PressInteraction
import androidx.compose.runtime.LaunchedEffect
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
 * [holdRipple] it doesn't shrink; a long press instead feeds the ripple the caller draws, until the finger lifts.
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
    val hold = holdRipple?.let { remember(it) { HoldRipple(it) } }
    if (hold != null) {
        LaunchedEffect(interaction, hold) {
            interaction.interactions.collect { event ->
                when (event) {
                    is PressInteraction.Press -> hold.press = event
                    is PressInteraction.Release, is PressInteraction.Cancel -> hold.hide()
                }
            }
        }
    }
    val scaleModifier = if (hold == null) {
        val pressed by interaction.collectIsPressedAsState()
        val scale by animateFloatAsState(
            targetValue = if (pressed) activeScale else 1f,
            animationSpec = spring(dampingRatio = 0.55f, stiffness = 600f),
            label = "pressScale",
        )
        Modifier.graphicsLayer { scaleX = scale; scaleY = scale }
    } else Modifier
    return this.then(scaleModifier)
        .combinedClickable(
            interactionSource = interaction,
            indication = null,
            enabled = enabled,
            // Started by the recognized long press: in a scrollable list the press interaction itself arrives late
            onLongClick = onLongClick?.let { longClick -> { hold?.show(); longClick() } },
            onClick = onClick,
        )
}

private class HoldRipple(private val source: MutableInteractionSource) {
    var press: PressInteraction.Press? = null
    private var shown: PressInteraction.Press? = null

    fun show() {
        val at = press ?: return
        if (shown == null) shown = PressInteraction.Press(at.pressPosition).also { source.tryEmit(it) }
    }

    fun hide() {
        press = null
        shown?.let { source.tryEmit(PressInteraction.Release(it)) }
        shown = null
    }
}

/** A drawable glyph (the RN app's custom PNGs or Material Symbols XML), tinted like `tintColor`. */
@Composable
fun TintedIcon(
    @DrawableRes res: Int,
    tint: Color?,
    size: Dp,
    modifier: Modifier = Modifier,
    height: Dp = size,
    contentDescription: String? = null,
) = TintedIcon(painterResource(res), tint, size, modifier, height, contentDescription)

/** A Material icon from `material-icons-core`, sized and tinted like the drawable glyphs. */
@Composable
fun TintedIcon(
    icon: ImageVector,
    tint: Color?,
    size: Dp,
    modifier: Modifier = Modifier,
    height: Dp = size,
    contentDescription: String? = null,
) = TintedIcon(rememberVectorPainter(icon), tint, size, modifier, height, contentDescription)

@Composable
fun TintedIcon(
    painter: Painter,
    tint: Color?,
    size: Dp,
    modifier: Modifier = Modifier,
    height: Dp = size,
    contentDescription: String? = null,
) {
    Image(
        painter = painter,
        contentDescription = contentDescription,
        colorFilter = tint?.let { ColorFilter.tint(it) },
        modifier = modifier.size(size, height),
    )
}

/** Screen height in dp, which the RN app uses to size station cards and the swap button. */
@Composable
fun screenHeightDp(): Float {
    val info = LocalWindowInfo.current
    val density = LocalDensity.current
    return with(density) { info.containerSize.height.toDp().value }
}

/** A phone in landscape: room for two columns, but not for the height a phone in portrait has */
@Composable
fun isPhoneInLandscape(): Boolean {
    val size = LocalWindowInfo.current.containerSize
    return with(LocalDensity.current) { size.width.toDp() >= 600.dp && size.height.toDp() < 480.dp }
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

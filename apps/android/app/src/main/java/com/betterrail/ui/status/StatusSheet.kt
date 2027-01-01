package com.betterrail.ui.status

import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.AnchoredDraggableDefaults
import androidx.compose.foundation.gestures.AnchoredDraggableState
import androidx.compose.foundation.gestures.DraggableAnchors
import androidx.compose.foundation.gestures.FlingBehavior
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.ScrollScope
import androidx.compose.foundation.gestures.anchoredDraggable
import androidx.compose.foundation.gestures.animateTo
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.tappableElement
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import com.betterrail.ui.map.MapCredit
import kotlin.math.max
import kotlin.math.roundToInt
import kotlinx.coroutines.launch

/** How high the sheet over the status map is: out of the map's way with no more than its name in view, half up, or under the status bar */
internal enum class SheetStop { Strip, Half, Full }

/** The sheet the page is on, over the status map, which shows its line: the page needs no map or window insets of its own */
internal val LocalStatusSheet = staticCompositionLocalOf<StatusSheet?> { null }

/** What a page on the sheet leaves free at its top for the drag handle; a station's photo runs under it */
internal val StatusSheetHandleRoom = 14.dp

private const val HALF_FRACTION = 0.52f

/** Under the handle a bar of buttons and a row of pills: what a station's card has at the top */
private val STRIP_HEIGHT = StatusSheetHandleRoom + 60.dp + 56.dp

/** Below the page, for where the sheet swings higher than it stays */
private val SWING = 48.dp

/** What the switch between a route's stations takes of their card's foot, over the navigation bar */
internal val StationSwitchRoom = 64.dp

/** What the sheet covers of a window [height] pixels high while it is at a stop below the top, with [foot] under what a strip shows */
@Composable
internal fun statusSheetCover(stop: SheetStop, height: Int, foot: Int): Int = LocalDensity.current.cover(stop, height, foot)

/**
 * The height in pixels of what is at the foot of a strip: a navigation bar with buttons, or the switch between a route's
 * stations over any. The line for gestures has room enough in the margin under a strip's pills.
 */
@Composable
internal fun statusSheetFoot(hasSwitch: Boolean): Int = with(LocalDensity.current) {
    if (hasSwitch) StationSwitchRoom.roundToPx() + WindowInsets.navigationBars.getBottom(this) else WindowInsets.tappableElement.getBottom(this)
}

private fun Density.cover(stop: SheetStop, height: Int, foot: Int) =
    if (stop == SheetStop.Strip) STRIP_HEIGHT.roundToPx() + foot else (height * HALF_FRACTION).toInt()

internal class StatusSheet(private val drag: AnchoredDraggableState<SheetStop>, private val motion: FiniteAnimationSpec<Float>, private val height: () -> Int) {
    /** Where it is, or is on its way to */
    val stop: SheetStop by derivedStateOf { drag.targetValue }

    /** How much of the window it covers now, in pixels */
    val covered: Int get() = height() - drag.requireOffset().roundToInt()

    /** How far it is on the last of its way down to the strip, where there is no longer room for all of a station's header: 0 to 1 */
    val folded: Float
        get() {
            val (strip, half) = drag.anchors.positionOf(SheetStop.Strip) to drag.anchors.positionOf(SheetStop.Half)
            return if (strip.isNaN()) 0f else 1 - ((strip - drag.requireOffset()) / (0.3f * (strip - half))).coerceIn(0f, 1f)
        }

    suspend fun go(stop: SheetStop) = drag.animateTo(if (drag.anchors.hasPositionFor(stop)) stop else SheetStop.Half, motion)
}

/**
 * A sheet that is drawn between three heights over the map, which gets the touches beside it (iOS ServiceStatusOverMap's detents;
 * Material's own has two). [handle]: whether it draws one, which some pages have over a photo. [foot]: what the page has at
 * the foot of a strip ([statusSheetFoot]).
 */
@Composable
internal fun StatusSheetOverMap(handle: Boolean, foot: Int, onSheet: @Composable (StatusSheet) -> Unit, page: @Composable () -> Unit) {
    val density = LocalDensity.current
    val statusBar = WindowInsets.statusBars.getTop(density)
    val scheme = MaterialTheme.colorScheme
    val motion = MaterialTheme.motionScheme.defaultSpatialSpec<Float>()
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val height = constraints.maxHeight
        val anchors = remember(height, statusBar, foot, density) {
            with(density) {
                val (strip, half) = cover(SheetStop.Strip, height, foot) to cover(SheetStop.Half, height, foot)
                DraggableAnchors {
                    // On a low window there is as little of the map to see either way
                    if (half - strip > 72.dp.toPx()) SheetStop.Strip at (height - strip).toFloat()
                    SheetStop.Half at (height - half).toFloat()
                    SheetStop.Full at statusBar + 8.dp.toPx()
                }
            }
        }
        fun SheetStop.orHalf() = takeIf(anchors::hasPositionFor) ?: SheetStop.Half
        val drag = rememberSaveable(
            saver = Saver<AnchoredDraggableState<SheetStop>, String>(
                save = { it.targetValue.name },
                restore = { AnchoredDraggableState(SheetStop.valueOf(it).orHalf(), anchors) },
            ),
        ) { AnchoredDraggableState(SheetStop.Half, anchors) }
        SideEffect { drag.updateAnchors(anchors, drag.targetValue.orHalf()) }
        val sheet = remember(drag, motion, height) { StatusSheet(drag, motion) { height } }
        onSheet(sheet)

        MapCredit(
            Modifier.align(Alignment.BottomStart)
                .offset { IntOffset(0, max(drag.requireOffset(), anchors.positionOf(SheetStop.Half)).roundToInt() - height) }
                .padding(start = 8.dp, bottom = 8.dp),
        )

        val fling = AnchoredDraggableDefaults.flingBehavior(drag, positionalThreshold = { with(density) { 56.dp.toPx() } }, animationSpec = motion)
        // Drawn up, the sheet stops under the status bar
        val pageHeight = with(density) { (height - anchors.positionOf(SheetStop.Full)).toDp() }
        Surface(
            shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
            color = scheme.surface,
            shadowElevation = 6.dp,
            modifier = Modifier
                .offset { IntOffset(0, drag.requireOffset().roundToInt()) }
                .fillMaxWidth()
                .wrapContentHeight(Alignment.Top, unbounded = true)
                .height(pageHeight + SWING)
                .nestedScroll(remember(drag, fling) { SheetScroll(drag, fling) })
                .anchoredDraggable(drag, Orientation.Vertical, flingBehavior = fling),
        ) {
            Box {
                if (handle) {
                    Box(Modifier.align(Alignment.TopCenter).padding(top = 10.dp).size(width = 32.dp, height = 4.dp).background(scheme.outlineVariant, CircleShape))
                }
                Box(Modifier.fillMaxWidth().height(pageHeight)) {
                    CompositionLocalProvider(LocalStatusSheet provides sheet, content = page)
                }
                HandleTouch(sheet)
            }
        }
    }
}

/** A tap on the handle takes the sheet up, and down again from the top */
@Composable
private fun BoxScope.HandleTouch(sheet: StatusSheet) {
    val scope = rememberCoroutineScope()
    fun go(stop: SheetStop): Boolean {
        scope.launch { sheet.go(stop) }
        return true
    }
    Box(
        Modifier.align(Alignment.TopCenter).width(64.dp).height(StatusSheetHandleRoom)
            .clickable(interactionSource = null, indication = null) { go(if (sheet.stop == SheetStop.Half) SheetStop.Full else SheetStop.Half) }
            .semantics {
                if (sheet.stop != SheetStop.Full) expand { go(if (sheet.stop == SheetStop.Half) SheetStop.Full else SheetStop.Half) }
                if (sheet.stop != SheetStop.Strip) collapse { go(if (sheet.stop == SheetStop.Half) SheetStop.Strip else SheetStop.Half) }
            },
    )
}

/** Up, the sheet is drawn before the page on it scrolls, and down once the page is at its top (as Material's sheets are) */
private class SheetScroll(private val drag: AnchoredDraggableState<SheetStop>, private val fling: FlingBehavior) : NestedScrollConnection {
    override fun onPreScroll(available: Offset, source: NestedScrollSource) =
        if (available.y < 0 && source == NestedScrollSource.UserInput) Offset(0f, drag.dispatchRawDelta(available.y)) else Offset.Zero

    override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource) =
        if (available.y != 0f && source == NestedScrollSource.UserInput) Offset(0f, drag.dispatchRawDelta(available.y)) else Offset.Zero

    override suspend fun onPreFling(available: Velocity): Velocity {
        if (available.y >= 0 || drag.requireOffset() <= drag.anchors.minPosition()) return Velocity.Zero
        settle(available.y)
        return available
    }

    override suspend fun onPostFling(consumed: Velocity, available: Velocity) = Velocity(consumed.x, settle(available.y))

    private suspend fun settle(velocity: Float): Float {
        var left = velocity
        drag.anchoredDrag { anchors ->
            val scroll = object : ScrollScope {
                override fun scrollBy(pixels: Float): Float {
                    val from = drag.requireOffset()
                    val to = (from + pixels).coerceIn(anchors.minPosition(), anchors.maxPosition())
                    dragTo(to)
                    return to - from
                }
            }
            left = with(fling) { scroll.performFling(velocity) }
        }
        return left
    }
}

package com.betterrail.ui.routedetails

import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.spring
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/**
 * Holds the timeline at the boarding station while the train's earlier stops wait above it: a pull past the station drags at a
 * fraction of the finger's speed, then gives way with a tick, and the stops scroll freely until the station is back at the top.
 * A shorter pull springs back (iOS: `EarlierStopsDetent.swift`).
 *
 * The stops unroll above the scrolled content by [reveal], so the scroll itself stays at its top while they show.
 */
class EarlierStopsDetent(private val scope: CoroutineScope, private val pullLength: Float, private val onGiveWay: () -> Unit) {
    /** The stops' full height; 0 without any */
    var stopsHeight by mutableIntStateOf(0)
    /** Only the trains after a change have earlier stops: with none to drag here, the pull at the top just gives way */
    var pullsWithoutStops = false
    private var pulledWithoutStops = 0f
    /** How far the finger pulled the stops down */
    private var pulled by mutableFloatStateOf(0f)
    /** How far they trail it */
    private var lag by mutableFloatStateOf(0f)
    private var isOpen = false
    private var motion: Job? = null

    val reveal get() = (pulled - lag).coerceIn(0f, stopsHeight.toFloat())
    val showsStops by derivedStateOf { pulled > 0f }

    val connection = object : NestedScrollConnection {
        // Back up, the stops go before the timeline scrolls
        override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
            if (available.y < 0f) pulledWithoutStops = 0f
            return if (available.y < 0f && pulled > 0f) Offset(0f, moveBy(available.y)) else Offset.Zero
        }

        // Down, they come once the timeline is at its top; a fling stops there until they've given way
        override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
            if (available.y <= 0f || !isOpen && source != NestedScrollSource.UserInput) return Offset.Zero
            if (stopsHeight > 0) return Offset(0f, moveBy(available.y))
            if (pullsWithoutStops) pullWithoutStops(available.y)
            // Left to the overscroll, which stretches as the finger pulls
            return Offset.Zero
        }

        override suspend fun onPreFling(available: Velocity): Velocity {
            pulledWithoutStops = 0f
            if (isOpen || pulled == 0f) return Velocity.Zero
            move { animate(pulled, 0f, animationSpec = spring(stiffness = Spring.StiffnessMediumLow)) { value, _ -> hold(value) } }
            // Either way: a fling up would stop the return halfway
            return available
        }
    }

    /** All the way or back, without a pull */
    fun toggle() {
        if (stopsHeight == 0) return
        if (showsStops) {
            isOpen = false
            pulled = reveal / RESISTANCE
            move { animate(pulled, 0f, animationSpec = spring(stiffness = Spring.StiffnessMediumLow)) { value, _ -> hold(value) } }
        } else {
            isOpen = true
            pulled = stopsHeight.toFloat()
            catchUp(from = pulled)
        }
    }

    /** The route has no such stops anymore */
    fun reset() {
        motion?.cancel()
        stopsHeight = 0
        isOpen = false
        hold(0f)
    }

    private fun moveBy(delta: Float): Float {
        if (isOpen) {
            // The stops may have been laid out shorter since
            val before = pulled.coerceAtMost(stopsHeight.toFloat())
            pulled = (before + delta).coerceIn(0f, stopsHeight.toFloat())
            if (pulled == 0f) {
                isOpen = false
                motion?.cancel()
                lag = 0f
            }
            return pulled - before
        }
        motion?.cancel()
        val before = pulled
        hold((before + delta).coerceAtLeast(0f))
        if (pulled > pullLength) giveWay()
        return if (delta > 0f) delta else pulled - before
    }

    private fun pullWithoutStops(delta: Float) {
        pulledWithoutStops += delta
        if (pulledWithoutStops <= pullLength) return
        pulledWithoutStops = 0f
        pullsWithoutStops = false
        onGiveWay()
    }

    private fun hold(pull: Float) {
        pulled = pull
        lag = pull * (1 - RESISTANCE)
    }

    private fun giveWay() {
        val shown = reveal
        isOpen = true
        pulled = pulled.coerceAtMost(stopsHeight.toFloat())
        catchUp(from = pulled - shown)
        onGiveWay()
    }

    private fun catchUp(from: Float) {
        lag = from
        move { animate(from, 0f, animationSpec = spring(stiffness = Spring.StiffnessMediumLow)) { value, _ -> lag = value } }
    }

    private fun move(block: suspend () -> Unit) {
        motion?.cancel()
        motion = scope.launch { block() }
    }

    private companion object {
        const val RESISTANCE = 0.35f
    }
}

@Composable
fun rememberEarlierStopsDetent(onGiveWay: () -> Unit): EarlierStopsDetent {
    val scope = rememberCoroutineScope()
    val pullLength = with(LocalDensity.current) { 120.dp.toPx() }
    val giveWay by rememberUpdatedState(onGiveWay)
    return remember(scope, pullLength) { EarlierStopsDetent(scope, pullLength) { giveWay() } }
}

/** The earlier stops, unrolled from their bottom as far as the detent lets them. */
@Composable
fun EarlierStops(detent: EarlierStopsDetent, stops: @Composable () -> Unit) {
    // Out of sight until pulled, so they wait for the screen's enter transition
    var composed by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        delay(400)
        composed = true
    }
    DisposableEffect(detent) { onDispose(detent::reset) }
    if (!composed) return
    Column(
        Modifier
            .then(if (detent.showsStops) Modifier else Modifier.clearAndSetSemantics { })
            .clipToBounds()
            .layout { measurable, constraints ->
                val column = measurable.measure(constraints)
                detent.stopsHeight = column.height
                val height = detent.reveal.roundToInt()
                layout(column.width, height) { column.place(0, height - column.height) }
            }
            .padding(top = 16.dp),
    ) { stops() }
}

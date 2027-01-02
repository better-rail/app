package com.betterrail.ui.components

import androidx.compose.animation.core.withInfiniteAnimationFrameNanos
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.progressSemantics
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.flow.collectLatest
import kotlin.coroutines.coroutineContext
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * The app's loading indicator, after Material's: one shape in one colour that turns a quarter and springs into the
 * next. The shapes are a trip's: a train, a station's pin, a clock, a ticket and a signal. It rests on each for a
 * moment, and stays on the train when the device has animations turned off.
 */
@Composable
fun LoadingIndicator(modifier: Modifier = Modifier, color: Color = MaterialTheme.colorScheme.primary) {
    // Which shape it is leaving, and how far it is into the next: 0 while it rests, so a resting indicator draws nothing new
    var beat by remember { mutableIntStateOf(0) }
    var progress by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(Unit) {
        val motion = coroutineContext[MotionDurationScale]
        // The device's animation setting can change while the indicator shows: it starts over from the train each time
        snapshotFlow { motion?.scaleFactor ?: 1f }.collectLatest { scale ->
            beat = 0
            progress = 0f
            if (scale <= 0f) return@collectLatest
            var start = -1L
            // One callback for all the frames
            val frame: (Long) -> Unit = { now ->
                if (start < 0) start = now
                val elapsed = ((now - start) / scale).toLong()
                beat = (elapsed / BEAT_NANOS % LoadingShapes.all.size).toInt()
                progress = LoadingMorph.progress((elapsed % BEAT_NANOS) / NANOS_IN_SECOND)
            }
            // Each frame asks the policy that tests install, which skips animations that never end
            while (true) withInfiniteAnimationFrameNanos(frame)
        }
    }

    val path = remember { Path() }
    Spacer(
        modifier
            .progressSemantics()
            .size(48.dp)
            // Its own layer, for the holes cut out of the shape
            .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
            // The morph is read here, so a frame redraws the shape and nothing is recomposed
            .drawBehind { drawLoadingShape(beat, progress, color, path) },
    )
}

/** The timing of one beat: a rest on a shape, then Material's spring into the next. */
internal object LoadingMorph {
    /** Seconds from one shape to the next, and how many of them it rests for first. */
    const val BEAT = 1f
    const val REST = 0.38f

    /** Material's spring for its loading indicator. */
    private const val STIFFNESS = 200f
    private const val DAMPING = 0.6f

    /** How far into the next shape it is, [sinceBeat] seconds into a beat: 0 at rest, past 1 for a moment, then 1. */
    fun progress(sinceBeat: Float): Float = spring(sinceBeat - REST)

    fun spring(seconds: Float): Float {
        if (seconds <= 0f) return 0f
        val natural = sqrt(STIFFNESS)
        val damped = natural * sqrt(1 - DAMPING * DAMPING)
        val decay = DAMPING * natural
        return 1f - exp(-decay * seconds) * (cos(damped * seconds) + decay / damped * sin(damped * seconds))
    }

    /**
     * How far out the outline is in direction [step], [progress] of the way from one shape to the next, in the shapes'
     * units: each turns a quarter on the way, and the new one lands upright.
     */
    fun radius(from: LoadingShape, to: LoadingShape, step: Int, progress: Float): Float {
        val blend = blend(progress)
        // At rest and past the next shape, only one of the two has a part
        val outline = when {
            blend <= 0f -> from.radius(step, QUARTER_STEPS * progress)
            blend >= 1f -> to.radius(step, -QUARTER_STEPS * (1 - progress))
            else -> {
                val leaving = from.radius(step, QUARTER_STEPS * progress)
                leaving + (to.radius(step, -QUARTER_STEPS * (1 - progress)) - leaving) * blend
            }
        }
        return outline * swell(progress)
    }

    /**
     * How much of the next shape the outline is. It stops at 1: past it the spring turns and swells the new shape
     * ([swell]), and the one it came from is left out, or its corners would dent the new one's sides.
     */
    fun blend(progress: Float): Float = progress.coerceAtMost(1f)

    /** The outline's size as the spring overshoots: a little over 1, then back. */
    fun swell(progress: Float): Float = 1f + (progress - 1f).coerceAtLeast(0f) * SWELL

    /** The outgoing shape's holes close over the first part of the morph, 1 to 0. */
    fun closing(progress: Float): Float = 1f - ease((progress / HOLES_CLOSED).coerceIn(0f, 1f))

    /** The incoming shape's holes open over the last part of it, 0 to 1, and a little past as the spring overshoots. */
    fun opening(progress: Float): Float = when {
        progress < HOLES_OPEN -> 0f
        progress < 1f -> ease((progress - HOLES_OPEN) / (1f - HOLES_OPEN))
        else -> 1f + (progress - 1f) * HOLES_BOUNCE
    }

    private fun ease(part: Float): Float = part * part * (3 - 2 * part)

    private const val HOLES_CLOSED = 0.4f
    private const val HOLES_OPEN = 0.55f
    private const val HOLES_BOUNCE = 1.5f
    private const val SWELL = 0.5f
}

/** A hole in a shape, in the shape's own units. */
internal sealed interface LoadingCut {
    val x: Float
    val y: Float

    class Dot(override val x: Float, override val y: Float, val radius: Float) : LoadingCut

    /** A rounded box about its middle. */
    class Box(override val x: Float, override val y: Float, val width: Float, val height: Float, val corner: Float) : LoadingCut

    /** A clock's hand, from ([x], [y]) to its tip. */
    class Hand(override val x: Float, override val y: Float, val tipX: Float, val tipY: Float, val width: Float) : LoadingCut
}

/**
 * One of the indicator's shapes, about the middle of a box that runs from -1 to 1: its [outline] as x, y pairs going
 * clockwise on screen, and its holes.
 */
internal class LoadingShape(outline: FloatArray, val cuts: List<LoadingCut>) {
    /** How far out the outline is in each of [LoadingShapes.STEPS] directions, clockwise from the right. */
    val radii = FloatArray(LoadingShapes.STEPS)

    init {
        val step = 2 * PI / LoadingShapes.STEPS
        val count = outline.size / 2
        // Each side of the outline gives the directions between its two ends
        for (k in 0 until count) {
            val px = outline[k * 2].toDouble()
            val py = outline[k * 2 + 1].toDouble()
            val next = (k + 1) % count
            val ex = outline[next * 2] - px
            val ey = outline[next * 2 + 1] - py
            val from = atan2(py, px)
            var sweep = atan2(py + ey, px + ex) - from
            if (sweep < -PI) sweep += 2 * PI
            if (sweep <= 0) continue
            // A hair wider than the side, so a direction that falls on a corner is not missed
            for (i in ceil(from / step - SLACK).toInt()..floor((from + sweep) / step + SLACK).toInt()) {
                val dx = cos(i * step)
                val dy = sin(i * step)
                val across = dx * ey - dy * ex
                if (abs(across) <= 1e-9) continue
                // The outermost, where a direction meets the outline more than once (just inside the corners of the ticket's bites)
                val index = i.mod(LoadingShapes.STEPS)
                radii[index] = max(radii[index], ((px * ey - py * ex) / across).toFloat())
            }
        }
    }

    /** The outline's distance in direction [step] once the shape is turned by [turned] steps, between the two nearest it knows. */
    fun radius(step: Int, turned: Float): Float {
        val at = (step - turned).mod(LoadingShapes.STEPS.toFloat())
        val low = at.toInt() % LoadingShapes.STEPS
        val part = at - at.toInt()
        return radii[low] * (1 - part) + radii[(low + 1) % LoadingShapes.STEPS] * part
    }

    private companion object {
        const val SLACK = 1e-3
    }
}

/** The shapes, in the order the indicator goes through them: worked out once, with the first indicator. */
internal object LoadingShapes {
    const val STEPS = 360

    /** The part of the box's width that one unit of a shape takes: the widest shape fits as it turns. */
    const val SCALE = 0.4f

    val all: List<LoadingShape> by lazy(LazyThreadSafetyMode.PUBLICATION) { listOf(train(), pin(), clock(), ticket(), signal()) }

    /** The front of a train: a windscreen and two lamps. */
    private fun train() = LoadingShape(
        box(0.76f, 0.94f, top = 0.6f, bottom = 0.3f, belowMiddle = 0.9f),
        listOf(LoadingCut.Box(0f, -0.36f, 1f, 0.62f, 0.2f), LoadingCut.Dot(-0.42f, 0.44f, 0.13f), LoadingCut.Dot(0.42f, 0.44f, 0.13f)),
    )

    /** A station on the map. */
    private fun pin() = LoadingShape(
        // Round the head from one side of the point to the other, then the point
        Outline().arc(0f, -0.22f, 0.72f, 143.7f, 396.3f, 48).point(0f, 0.98f).points(),
        listOf(LoadingCut.Dot(0f, -0.22f, 0.28f)),
    )

    /** The time of a departure. */
    private fun clock() = LoadingShape(
        Outline().arc(0f, 0f, 0.92f, 0f, 360f, 96).points(),
        listOf(LoadingCut.Hand(0f, 0f, 0f, -0.52f, 0.17f), LoadingCut.Hand(0f, 0f, 0.36f, 0.2f, 0.17f)),
    )

    /** A ticket: a bite out of each end, and its perforation. */
    private fun ticket(): LoadingShape {
        val x = 0.96f
        val y = 0.64f
        val bite = 0.22f
        val corner = 0.18f
        return LoadingShape(
            Outline()
                .corner(-x, -bite, -x, -y, x, -y, corner).corner(-x, -y, x, -y, x, -bite, corner).arc(x, 0f, bite, 270f, 90f, 24)
                .corner(x, bite, x, y, -x, y, corner).corner(x, y, -x, y, -x, bite, corner).arc(-x, 0f, bite, 90f, -90f, 24)
                .points(),
            listOf(LoadingCut.Dot(0.36f, -0.36f, 0.075f), LoadingCut.Dot(0.36f, 0f, 0.075f), LoadingCut.Dot(0.36f, 0.36f, 0.075f)),
        )
    }

    /** A signal and its three lights. */
    private fun signal() = LoadingShape(
        box(0.52f, 0.96f, top = 0.52f, bottom = 0.52f),
        listOf(LoadingCut.Dot(0f, -0.5f, 0.19f), LoadingCut.Dot(0f, 0f, 0.19f), LoadingCut.Dot(0f, 0.5f, 0.19f)),
    )

    /** A box about the middle, [halfWidth] to each side, with its top corners rounded by [top] and its bottom ones by [bottom]. */
    private fun box(halfWidth: Float, aboveMiddle: Float, top: Float, bottom: Float, belowMiddle: Float = aboveMiddle): FloatArray = Outline()
        .corner(-halfWidth, belowMiddle, -halfWidth, -aboveMiddle, halfWidth, -aboveMiddle, top)
        .corner(-halfWidth, -aboveMiddle, halfWidth, -aboveMiddle, halfWidth, belowMiddle, top)
        .corner(halfWidth, -aboveMiddle, halfWidth, belowMiddle, -halfWidth, belowMiddle, bottom)
        .corner(halfWidth, belowMiddle, -halfWidth, belowMiddle, -halfWidth, -aboveMiddle, bottom)
        .points()
}

/** Collects an outline's points. */
private class Outline {
    private val xy = ArrayList<Float>()

    fun point(x: Float, y: Float) = apply {
        xy += x
        xy += y
    }

    /** The corner at ([x], [y]) on the way from one point to another, rounded by [radius] or by half its shorter side. */
    fun corner(fromX: Float, fromY: Float, x: Float, y: Float, toX: Float, toY: Float, radius: Float) = apply {
        val before = hypot(fromX - x, fromY - y)
        val after = hypot(toX - x, toY - y)
        val cut = min(radius, min(before, after) / 2)
        val inX = x + (fromX - x) / before * cut
        val inY = y + (fromY - y) / before * cut
        val outX = x + (toX - x) / after * cut
        val outY = y + (toY - y) / after * cut
        for (k in 0..CORNER_STEPS) {
            val along = k.toFloat() / CORNER_STEPS
            val left = 1 - along
            point(left * left * inX + 2 * left * along * x + along * along * outX, left * left * inY + 2 * left * along * y + along * along * outY)
        }
    }

    /** Part of a circle, between two directions in degrees clockwise from the right. */
    fun arc(centreX: Float, centreY: Float, radius: Float, from: Float, to: Float, steps: Int) = apply {
        for (k in 0..steps) {
            val angle = Math.toRadians((from + (to - from) * k / steps).toDouble())
            point(centreX + radius * cos(angle).toFloat(), centreY + radius * sin(angle).toFloat())
        }
    }

    fun points(): FloatArray = xy.toFloatArray()

    private companion object {
        const val CORNER_STEPS = 10
    }
}

/** The shape [progress] of the way from the one at [beat] to the next, and the holes of both. */
private fun DrawScope.drawLoadingShape(beat: Int, progress: Float, color: Color, path: Path) {
    val shapes = LoadingShapes.all
    val from = shapes[beat % shapes.size]
    val to = shapes[(beat + 1) % shapes.size]
    val unit = size.minDimension * LoadingShapes.SCALE
    val middle = Offset(size.width / 2, size.height / 2)
    path.rewind()
    for (step in 0 until LoadingShapes.STEPS) {
        val radius = LoadingMorph.radius(from, to, step, progress) * unit
        val x = middle.x + radius * DIRECTIONS[step * 2]
        val y = middle.y + radius * DIRECTIONS[step * 2 + 1]
        if (step == 0) path.moveTo(x, y) else path.lineTo(x, y)
    }
    path.close()
    drawPath(path, color)
    val closing = LoadingMorph.closing(progress)
    val opening = LoadingMorph.opening(progress)
    // By index: a loop over the lists would make an iterator every frame
    for (i in from.cuts.indices) cutOut(from.cuts[i], closing, QUARTER_TURN * progress, middle, unit)
    for (i in to.cuts.indices) cutOut(to.cuts[i], opening, -QUARTER_TURN * (1 - progress), middle, unit)
}

/** Clears [cut] out of what is drawn, turned with its shape by [degrees] and grown from its own place to [grown] of its size. */
private fun DrawScope.cutOut(cut: LoadingCut, grown: Float, degrees: Float, middle: Offset, unit: Float) {
    if (grown < CUT_LEAST) return
    withTransform({
        translate(middle.x, middle.y)
        rotate(degrees, Offset.Zero)
        translate(cut.x * unit, cut.y * unit)
        scale(grown * unit, grown * unit, Offset.Zero)
    }) {
        when (cut) {
            is LoadingCut.Dot -> drawCircle(Color.Black, cut.radius, Offset.Zero, blendMode = BlendMode.Clear)
            is LoadingCut.Box -> drawRoundRect(
                Color.Black,
                Offset(-cut.width / 2, -cut.height / 2),
                Size(cut.width, cut.height),
                CornerRadius(cut.corner),
                blendMode = BlendMode.Clear,
            )
            is LoadingCut.Hand -> drawLine(
                Color.Black,
                Offset.Zero,
                Offset(cut.tipX - cut.x, cut.tipY - cut.y),
                cut.width,
                StrokeCap.Round,
                blendMode = BlendMode.Clear,
            )
        }
    }
}

private const val NANOS_IN_SECOND = 1e9f
private val BEAT_NANOS = (LoadingMorph.BEAT * NANOS_IN_SECOND).toLong()
private const val QUARTER_STEPS = LoadingShapes.STEPS / 4f
private const val QUARTER_TURN = 90f

/** A hole smaller than this part of its size is not drawn. */
private const val CUT_LEAST = 0.01f

/** The x and y of a unit step in each of the shapes' directions. */
private val DIRECTIONS = FloatArray(LoadingShapes.STEPS * 2) {
    val angle = 2 * PI * (it / 2) / LoadingShapes.STEPS
    (if (it % 2 == 0) cos(angle) else sin(angle)).toFloat()
}

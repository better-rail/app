package com.betterrail.ui.routeshare

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import com.betterrail.R
import com.betterrail.data.links.RouteShareLink
import com.betterrail.ui.theme.Heebo
import kotlin.math.floor

private const val WIDTH = 1200f
private const val HEIGHT = 630f
private const val PAD = 64f
private const val CONTENT_WIDTH = WIDTH - 2 * PAD
/** Baseline of the bottom line of text */
private const val BOTTOM = HEIGHT - PAD

// Text is measured in the picture's own units: 1 sp is 1 of its 1200 pixels
private val Units = Density(1f, 1f)

private val Shade = Brush.verticalGradient(
    0f to Color.Black.copy(alpha = 0.5f),
    0.3f to Color.Black.copy(alpha = 0.06f),
    0.4f to Color.Black.copy(alpha = 0.14f),
    0.6f to Color.Black.copy(alpha = 0.55f),
    1f to Color.Black.copy(alpha = 0.88f),
)
private val BrandGradient = Brush.linearGradient(
    0f to Color(0xFF2AA4F4),
    0.55f to Color(0xFF0A6FBF),
    1f to Color(0xFF0C3A66),
)

/**
 * The website's Open Graph picture for a journey (`apps/web/src/lib/og/hero.ts`), laid out on its 1200×630 grid and
 * scaled to the width it gets, over the origin's [photo]. Chat apps unfurl the shared link into it; it follows the page's language, not the app's.
 */
@Composable
fun RouteShareCard(link: RouteShareLink, photo: String?, modifier: Modifier = Modifier) {
    val measurer = rememberTextMeasurer()
    val icon = painterResource(R.drawable.app_icon)
    Box(modifier.aspectRatio(WIDTH / HEIGHT).clipToBounds().background(Color(0xFF0C3A66))) {
        if (photo != null) {
            AsyncImage(photo, null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        } else {
            Box(Modifier.fillMaxSize().background(BrandGradient))
        }
        Box(Modifier.fillMaxSize().background(Shade))
        Canvas(Modifier.fillMaxSize()) {
            scale(size.width / WIDTH, pivot = Offset.Zero) {
                val rtl = link.isHebrew
                brand(measurer, icon, rtl)
                trip(measurer, link, rtl)
            }
        }
    }
}

private fun style(size: Float, weight: FontWeight, rtl: Boolean) = TextStyle(
    color = Color.White,
    fontFamily = Heebo,
    fontWeight = weight,
    fontSize = size.sp,
    textDirection = if (rtl) TextDirection.Rtl else TextDirection.Ltr,
)

private fun TextMeasurer.line(text: String, style: TextStyle, rtl: Boolean): TextLayoutResult = measure(
    text,
    style,
    overflow = TextOverflow.Ellipsis,
    maxLines = 1,
    constraints = Constraints(maxWidth = CONTENT_WIDTH.toInt()),
    layoutDirection = if (rtl) LayoutDirection.Rtl else LayoutDirection.Ltr,
    density = Units,
)

/** Draws [layout] with its baseline on [baseline], from [x] along the reading direction (its right edge when [rtl]). */
private fun DrawScope.text(layout: TextLayoutResult, x: Float, baseline: Float, rtl: Boolean, alpha: Float = 1f) {
    val left = if (rtl) x - layout.size.width else x
    drawText(layout, topLeft = Offset(left, baseline - layout.firstBaseline), alpha = alpha)
}

/** The app icon on its white rounded tile, and the name, in the top corner the reading starts from */
private fun DrawScope.brand(measurer: TextMeasurer, icon: Painter, rtl: Boolean) {
    val tile = 44f
    val top = 52f
    val gap = 14f
    val name = measurer.line(if (rtl) "בטר רייל" else "Better Rail", style(28f, FontWeight.Bold, rtl), rtl)
    val tileX = if (rtl) WIDTH - PAD - tile else PAD
    drawRoundRect(Color.White, Offset(tileX, top), Size(tile, tile), CornerRadius(tile * 0.22f))
    // The bitmap has its own margin; the web sets the glyph at 58% of the tile
    val inset = 3f
    translate(tileX + inset, top + inset) {
        with(icon) { draw(Size(tile - 2 * inset, tile - 2 * inset)) }
    }
    val baseline = top + tile / 2 + 28f * 0.36f
    text(name, if (rtl) tileX - gap else tileX + tile + gap, baseline, rtl)
}

/** The day, the times large, then the route on one line, shrunk (down to 26) to fit like the web's `fitSize` */
private fun DrawScope.trip(measurer: TextMeasurer, link: RouteShareLink, rtl: Boolean) {
    val start = if (rtl) WIDTH - PAD else PAD
    val full = measurer.measure(link.routePhrase, style(40f, FontWeight.Bold, rtl), maxLines = 1, density = Units).size.width
    val routeSize = if (full > CONTENT_WIDTH) maxOf(26f, floor(40f * CONTENT_WIDTH / full)) else 40f
    val timesSize = 96f
    val timesBaseline = BOTTOM - routeSize * 0.75f - 24f

    val caption = measurer.line(link.date, style(30f, FontWeight.Medium, rtl), rtl)
    text(caption, start, timesBaseline - timesSize - 6f, rtl, alpha = 0.85f)

    // Departure, arrow, arrival from the reading edge, as the web's `row`
    val gap = timesSize * 0.3f
    val arrow = timesSize * 0.8f
    val timeStyle = style(timesSize, FontWeight.Bold, rtl)
    var cursor = start
    val advance = { width: Float -> cursor += if (rtl) -width else width }
    val departure = measurer.line(link.departure, timeStyle, rtl)
    text(departure, cursor, timesBaseline, rtl)
    advance(departure.size.width + gap)
    arrow(if (rtl) cursor - arrow else cursor, timesBaseline - timesSize * 0.36f, arrow, rtl)
    advance(arrow + gap)
    text(measurer.line(link.arrival, timeStyle, rtl), cursor, timesBaseline, rtl)

    text(measurer.line(link.routePhrase, style(routeSize, FontWeight.Bold, rtl), rtl), start, BOTTOM, rtl)
}

/** Lucide's arrow-right / arrow-left on a 24-unit box, stroked as the web draws it (Heebo has no arrows) */
private fun DrawScope.arrow(x: Float, centerY: Float, size: Float, rtl: Boolean) {
    val unit = size / 24f
    fun p(px: Float, py: Float) = Offset(x + px * unit, centerY - size / 2 + py * unit)
    val path = Path().apply {
        val (tail, tip, wing) = if (rtl) Triple(19f, 5f, 12f) else Triple(5f, 19f, 12f)
        p(tail, 12f).let { moveTo(it.x, it.y) }
        p(tip, 12f).let { lineTo(it.x, it.y) }
        p(wing, 5f).let { moveTo(it.x, it.y) }
        p(tip, 12f).let { lineTo(it.x, it.y) }
        p(wing, 19f).let { lineTo(it.x, it.y) }
    }
    drawPath(path, Color.White, style = Stroke(width = 3f * unit, cap = StrokeCap.Round, join = StrokeJoin.Round))
}

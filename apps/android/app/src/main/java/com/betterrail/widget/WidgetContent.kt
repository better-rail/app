package com.betterrail.widget

import android.os.Build
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceModifier
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.LocalContext
import androidx.glance.LocalSize
import androidx.glance.action.Action
import androidx.glance.action.clickable
import androidx.glance.appwidget.appWidgetBackground
import androidx.glance.appwidget.cornerRadius
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.ContentScale
import androidx.glance.layout.Spacer
import androidx.glance.layout.absolutePadding
import androidx.glance.layout.fillMaxHeight
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextAlign
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import com.betterrail.R

// The RN widget's colours; the widget looks the same in light and dark mode, as before
private val PhotoFallback = Color(0xFF16181D)
private val Scrim = Color(0xBF000000)
private val LargeScrim = Color(0xB3000000)
private val White = Color.White
private val NextLabel = Color(0xFFFF9999)
private val LargeNextLabel = Color(0xFFFA827E)
private val LaterLabel = Color(0xFF9C27B0)
private val Meta = Color(0xFFB6B9BA)
private val ArrivalGrey = Color(0xFF727378)
private val UpcomingHeader = Color(0xFF878892)
private val UpcomingTime = Color(0xFFCCCCCC)
private val Divider = Color(0x33FFFFFF)
private val MetricLabel = Color(0xB3FFFFFF)
private val TableHeader = Color(0xFFAEAEB2)
private val TableDivider = Color(0xFFE5E5EA)
private val TableText = Color(0xFF111111)
private val TableSecondary = Color(0xFF757575)

/**
 * The widget's direction comes from the app language alone, as the RN widget set it on its root. Glance rows follow
 * the launcher's direction (some launchers stay left-to-right in Hebrew), so side-by-side parts are placed in absolute
 * regions instead, with absolute text alignment.
 */
private class Direction(val rtl: Boolean) {
    val startText = if (rtl) TextAlign.Right else TextAlign.Left
    val endText = if (rtl) TextAlign.Left else TextAlign.Right

    /** A region `offset` from the start edge and `width` wide, in a container `total` wide. */
    fun region(offset: Dp, width: Dp, total: Dp): GlanceModifier {
        val other = (total - offset - width).coerceAtLeast(0.dp)
        return if (rtl) GlanceModifier.absolutePadding(left = other, right = offset) else GlanceModifier.absolutePadding(left = offset, right = other)
    }
}

private fun style(color: Color, size: TextUnit, weight: FontWeight = FontWeight.Medium, align: TextAlign? = null) =
    TextStyle(color = ColorProvider(color), fontSize = size, fontWeight = weight, textAlign = align)

private fun GlanceModifier.onTap(action: Action?) = if (action != null) clickable(action) else this

/** About how wide the headline time is, for laying out what sits beside it. */
@Composable
private fun timeWidth(ui: WidgetUi, size: TextUnit): Dp {
    val scale = LocalContext.current.resources.configuration.fontScale
    return (size.value * scale * if (ui.twelveHour) 4.6f else 3.0f).dp
}

/**
 * The widget for its current size. `tap` opens the route (or the config screen, or retries); `reverse` swaps the
 * direction when the stations are tapped. Previews pass neither.
 *
 * Glance text can't use a bundled font, so the widget uses the system font where the RN widget used Heebo.
 */
@Composable
fun WidgetContent(ui: WidgetUi, tap: Action?, reverse: Action?, layout: WidgetLayout? = null) {
    val size = LocalSize.current
    val direction = Direction(ui.rtl)
    // After a failure the whole widget retries, the stations included
    val stationsTap = if (ui.reversible && reverse != null && ui.tap !is WidgetTap.Retry) reverse else tap
    Box(
        GlanceModifier.fillMaxSize().appWidgetBackground()
            // The system radius exists from Android 12, where launchers round widgets; older ones stay square, as before
            .let { if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) it.cornerRadius(android.R.dimen.system_app_widget_background_radius) else it }
            .background(PhotoFallback).onTap(tap),
    ) {
        when (layout ?: WidgetLayouts.forSize(size.width.value, size.height.value)) {
            WidgetLayout.Compact -> Compact(ui, direction, stationsTap, size.width - 24.dp)
            WidgetLayout.Wide -> Wide(ui, direction, stationsTap, size.width, size.height)
            WidgetLayout.Large -> Large(ui, direction, stationsTap, size.width, size.height)
        }
    }
}

@Composable
private fun Photo(ui: WidgetUi) {
    ui.photo?.let { Image(ImageProvider(it), contentDescription = null, modifier = GlanceModifier.fillMaxSize(), contentScale = ContentScale.Crop) }
}

/** The origin, then the arrow and destination, both ellipsized within `width`. */
@Composable
private fun Stations(ui: WidgetUi, direction: Direction, stationsTap: Action?, width: Dp, titleSize: TextUnit, subtitleSize: TextUnit, arrow: Dp, gap: Dp, topGap: Dp) {
    Text(ui.title, modifier = GlanceModifier.fillMaxWidth().onTap(stationsTap), style = style(White, titleSize, FontWeight.Bold, direction.startText), maxLines = 1)
    Box(GlanceModifier.fillMaxWidth().padding(top = topGap).onTap(stationsTap), contentAlignment = Alignment.CenterStart) {
        Box(direction.region(0.dp, arrow, width)) {
            Image(ImageProvider(if (ui.rtl) R.drawable.widget_arrow_left else R.drawable.widget_arrow_right), contentDescription = null, modifier = GlanceModifier.size(arrow))
        }
        Box(direction.region(arrow + gap, width - arrow - gap, width)) {
            Text(ui.subtitle, modifier = GlanceModifier.fillMaxWidth(), style = style(White, subtitleSize, align = direction.startText), maxLines = 1)
        }
    }
}

@Composable
private fun Label(ui: WidgetUi, size: TextUnit, next: Color, direction: Direction) {
    val label = ui.label ?: return
    Text(label, modifier = GlanceModifier.fillMaxWidth(), style = style(if (ui.labelTone == LabelTone.Next) next else LaterLabel, size, FontWeight.Bold, direction.startText), maxLines = 1)
}

/** "Platform 3 ‧ Train 123" as one line, so its parts keep the language's order. */
@Composable
private fun MetaLine(ui: WidgetUi, direction: Direction) {
    val text = listOf(ui.platform, ui.train).filter { it.isNotEmpty() }.joinToString("  ‧  ")
    Text(text, modifier = GlanceModifier.fillMaxWidth(), style = style(Meta, 12.sp, align = direction.startText), maxLines = 1)
}

/** The headline time with the arrival beside it, on the end side. */
@Composable
private fun TimeAndArrival(ui: WidgetUi, direction: Direction, width: Dp, timeSize: TextUnit, arrivalSize: TextUnit) {
    val timeWidth = timeWidth(ui, timeSize)
    Box(GlanceModifier.fillMaxWidth(), contentAlignment = Alignment.CenterStart) {
        Box(direction.region(0.dp, timeWidth, width)) {
            Text(ui.time, modifier = GlanceModifier.fillMaxWidth(), style = style(White, timeSize, FontWeight.Bold, direction.startText), maxLines = 1)
        }
        val arrivalWidth = width - timeWidth - 12.dp
        // A narrow widget (resized to three columns) has no room for the arrival; it'd show as "…"
        if (arrivalWidth >= MIN_ARRIVAL_WIDTH) {
            Column(direction.region(timeWidth + 12.dp, arrivalWidth, width)) {
                Text(ui.headers.arrival, modifier = GlanceModifier.fillMaxWidth(), style = style(ArrivalGrey, 10.sp, align = direction.startText), maxLines = 1)
                Text(ui.arrival, modifier = GlanceModifier.fillMaxWidth(), style = style(ArrivalGrey, arrivalSize, FontWeight.Bold, direction.startText), maxLines = 1)
            }
        }
    }
}

/** 2×2: the next train under the origin's photo. */
@Composable
private fun Compact(ui: WidgetUi, direction: Direction, stationsTap: Action?, inner: Dp) {
    Box(GlanceModifier.fillMaxSize()) {
        Photo(ui)
        Column(GlanceModifier.fillMaxSize().background(Scrim).padding(12.dp)) {
            Stations(ui, direction, stationsTap, inner, 16.sp, 14.sp, arrow = 16.dp, gap = 4.dp, topGap = 4.dp)
            Column(GlanceModifier.fillMaxWidth().defaultWeight().padding(top = 6.dp, bottom = 8.dp), verticalAlignment = Alignment.Bottom) {
                Label(ui, 12.sp, NextLabel, direction)
                Text(ui.time, modifier = GlanceModifier.fillMaxWidth().padding(top = 2.dp), style = style(White, if (ui.twelveHour) 25.sp else 32.sp, FontWeight.Bold, direction.startText), maxLines = 1)
            }
            MetaLine(ui, direction)
        }
    }
}

/**
 * 4×2 (and 5×2): the next train with its arrival on the start side, the day's following departures on the end side
 * (in Hebrew: the train on the right, the list on the left).
 */
@Composable
private fun Wide(ui: WidgetUi, direction: Direction, stationsTap: Action?, width: Dp, height: Dp) {
    val inner = width - 24.dp
    val main = (inner - 1.dp) * (1.2f / 2.2f)
    // A gap before the divider, so long station names end in an ellipsis rather than at the line
    val mainContent = main - 10.dp
    val listStart = main + 1.dp + 14.dp
    val listWidth = (inner - listStart).coerceAtLeast(0.dp)
    val rows = ui.rows.take(minOf(ui.sameDayRows, WidgetLayouts.wideRows(height.value)))
    Box(GlanceModifier.fillMaxSize()) {
        Photo(ui)
        Box(GlanceModifier.fillMaxSize().background(Scrim).padding(12.dp)) {
            Column(GlanceModifier.fillMaxHeight().then(direction.region(0.dp, mainContent, inner))) {
                Stations(ui, direction, stationsTap, mainContent, 16.sp, 14.sp, arrow = 16.dp, gap = 4.dp, topGap = 6.dp)
                Column(GlanceModifier.fillMaxWidth().defaultWeight().padding(top = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.Bottom) {
                    Label(ui, 12.sp, NextLabel, direction)
                    TimeAndArrival(ui, direction, mainContent, if (ui.twelveHour) 25.sp else 32.sp, if (ui.twelveHour) 15.sp else 18.sp)
                }
                MetaLine(ui, direction)
            }
            // A Box: Glance's Spacer is a Space view, which draws no background
            Box(GlanceModifier.fillMaxHeight().then(direction.region(main, 1.dp, inner)).padding(vertical = 8.dp)) {
                Box(GlanceModifier.fillMaxSize().background(Divider)) {}
            }
            Column(GlanceModifier.fillMaxHeight().then(direction.region(listStart, listWidth, inner))) {
                Text(ui.headers.upcoming, modifier = GlanceModifier.fillMaxWidth().padding(bottom = 8.dp), style = style(UpcomingHeader, 12.sp, FontWeight.Bold, TextAlign.Center), maxLines = 1)
                // Departure on the start half, arrival on the end half, with a gap between that they can't cross
                val half = (listWidth - 8.dp) / 2
                rows.forEach { row ->
                    Box(GlanceModifier.fillMaxWidth().padding(bottom = 3.dp)) {
                        Box(direction.region(0.dp, half, listWidth)) {
                            Text(row.departure, modifier = GlanceModifier.fillMaxWidth(), style = style(UpcomingTime, 14.sp, FontWeight.Bold, direction.startText), maxLines = 1)
                        }
                        Box(direction.region(half + 8.dp, half, listWidth)) {
                            Text(row.arrival, modifier = GlanceModifier.fillMaxWidth(), style = style(ArrivalGrey, 14.sp, align = direction.endText), maxLines = 1)
                        }
                    }
                }
            }
        }
    }
}

private val MIN_ARRIVAL_WIDTH = 52.dp

private val TableWeights = listOf(1.05f, 0.95f, 1.6f, 1.0f, 0.65f)

/** 4×3: the next train's details over the photo, then a timetable of the following departures. */
@Composable
private fun Large(ui: WidgetUi, direction: Direction, stationsTap: Action?, width: Dp, height: Dp) {
    val inner = width - 28.dp
    val columns = TableWeights.map { inner * (it / TableWeights.sum()) }
    val offsets = columns.runningFold(0.dp) { acc, w -> acc + w }
    val rows = ui.rows.take(WidgetLayouts.largeRows(height.value))
    Column(GlanceModifier.fillMaxSize().background(White)) {
        Box(GlanceModifier.fillMaxWidth().height(165.dp)) {
            Photo(ui)
            Column(GlanceModifier.fillMaxSize().background(LargeScrim).padding(start = 14.dp, top = 12.dp, end = 14.dp, bottom = 10.dp)) {
                Stations(ui, direction, stationsTap, inner, 17.sp, 13.5.sp, arrow = 14.dp, gap = 5.dp, topGap = 4.dp)
                Spacer(GlanceModifier.defaultWeight())
                if (ui.label != null) {
                    Column(GlanceModifier.fillMaxWidth().padding(top = 6.dp, bottom = 2.dp)) { Label(ui, 11.sp, LargeNextLabel, direction) }
                }
                // No train to detail (an error, no trains): the message instead, which the RN widget hid here
                if (ui.trainValue == WidgetUiFactory.NO_TRAIN && ui.platform.isNotEmpty()) {
                    Text(ui.platform, modifier = GlanceModifier.fillMaxWidth(), style = style(MetricLabel, 12.sp, align = direction.startText), maxLines = 2)
                } else {
                    val timeSize = if (ui.twelveHour) 25.sp else 32.sp
                    val timeWidth = timeWidth(ui, timeSize)
                    val metricWidth = (inner - timeWidth - 14.dp).coerceAtLeast(0.dp) / 3
                    Box(GlanceModifier.fillMaxWidth(), contentAlignment = Alignment.BottomStart) {
                        Box(direction.region(0.dp, timeWidth, inner)) {
                            Text(ui.time, modifier = GlanceModifier.fillMaxWidth(), style = style(White, timeSize, FontWeight.Bold, direction.startText), maxLines = 1)
                        }
                        val metrics = listOf(
                            Triple(ui.headers.arrival, ui.arrival, if (ui.twelveHour) 15.sp else 19.sp),
                            Triple(ui.headers.platform, ui.platformValue, 19.sp),
                            Triple(ui.headers.trainNumber, ui.trainValue, 19.sp),
                        )
                        metrics.forEachIndexed { index, (label, value, size) ->
                            Column(direction.region(timeWidth + 14.dp + metricWidth * index, metricWidth, inner)) {
                                Text(label, modifier = GlanceModifier.fillMaxWidth(), style = style(MetricLabel, 9.5.sp, FontWeight.Bold, direction.startText), maxLines = 1)
                                Text(value, modifier = GlanceModifier.fillMaxWidth(), style = style(White, size, FontWeight.Bold, direction.startText), maxLines = 1)
                            }
                        }
                    }
                }
            }
        }
        Column(GlanceModifier.fillMaxWidth().defaultWeight().background(White).padding(start = 14.dp, top = 8.dp, end = 14.dp, bottom = 6.dp)) {
            val headers = listOf(ui.headers.depart, ui.headers.arrive, ui.headers.duration, ui.headers.platform, ui.headers.train)
            TableRow(direction, columns, offsets, inner, GlanceModifier.padding(bottom = 4.dp)) { index ->
                headers[index] to style(TableHeader, if (index == 3) 9.5.sp else 10.sp, align = if (index == 4) direction.endText else direction.startText)
            }
            // Glance containers hold at most ten children, so the rows go in groups
            rows.chunked(5).forEach { group ->
                Column(GlanceModifier.fillMaxWidth()) {
                    group.forEach { row ->
                        Box(GlanceModifier.fillMaxWidth().height(1.dp).background(TableDivider)) {}
                        TableRow(direction, columns, offsets, inner, GlanceModifier.height(28.dp)) { index ->
                            when (index) {
                                0 -> row.departure to style(TableText, 14.5.sp, FontWeight.Bold, direction.startText)
                                1 -> row.arrival to style(TableSecondary, 13.5.sp, align = direction.startText)
                                2 -> row.duration to style(TableSecondary, 13.sp, align = direction.startText)
                                3 -> row.platform to style(TableSecondary, 13.5.sp, align = direction.startText)
                                else -> row.train to style(TableHeader, 13.sp, align = direction.endText)
                            }
                        }
                    }
                }
            }
        }
    }
}

/** A table row: each column in its own region, the first on the start side. */
@Composable
private fun TableRow(direction: Direction, columns: List<Dp>, offsets: List<Dp>, total: Dp, modifier: GlanceModifier, cell: (Int) -> Pair<String, TextStyle>) {
    Box(modifier.fillMaxWidth(), contentAlignment = Alignment.CenterStart) {
        columns.indices.forEach { index ->
            val (text, textStyle) = cell(index)
            Box(direction.region(offsets[index], columns[index], total)) {
                Text(text, modifier = GlanceModifier.fillMaxWidth().padding(horizontal = 2.dp), style = textStyle, maxLines = 1)
            }
        }
    }
}

package com.betterrail.widget

import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.content.res.Resources
import android.os.Build
import android.text.TextUtils
import android.view.View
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
import androidx.glance.layout.Row
import androidx.glance.layout.RowScope
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxHeight
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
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
 * Glance lays a widget out in the launcher's direction. The RN widget followed the app language instead, so when the
 * two differ, rows run in reverse and start/end swap. A launcher without RTL support (TCL's) stays left-to-right even
 * in Hebrew, so its manifest flag counts too.
 */
private class Direction(val appRtl: Boolean, hostRtl: Boolean) {
    val mirror = appRtl != hostRtl
    val start = if (mirror) Alignment.End else Alignment.Start
    val end = if (mirror) Alignment.Start else Alignment.End
    val startText = if (appRtl) TextAlign.Right else TextAlign.Left
    val endText = if (appRtl) TextAlign.Left else TextAlign.Right
    fun <T> ordered(items: List<T>) = if (mirror) items.asReversed() else items
    fun padding(modifier: GlanceModifier, start: Dp = 0.dp, top: Dp = 0.dp, end: Dp = 0.dp, bottom: Dp = 0.dp) =
        if (mirror) modifier.padding(start = end, top = top, end = start, bottom = bottom) else modifier.padding(start = start, top = top, end = end, bottom = bottom)
}

/** Whether the home screen lays widgets out right-to-left: an RTL system language and a launcher that supports it. */
internal fun hostIsRtl(context: Context): Boolean {
    if (TextUtils.getLayoutDirectionFromLocale(Resources.getSystem().configuration.locales[0]) != View.LAYOUT_DIRECTION_RTL) return false
    val home = runCatching {
        context.packageManager.resolveActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), PackageManager.MATCH_DEFAULT_ONLY)
    }.getOrNull()?.activityInfo?.applicationInfo ?: return true
    return home.flags and ApplicationInfo.FLAG_SUPPORTS_RTL != 0
}

private fun style(color: Color, size: TextUnit, weight: FontWeight = FontWeight.Medium, align: TextAlign? = null) =
    TextStyle(color = ColorProvider(color), fontSize = size, fontWeight = weight, textAlign = align)

private fun GlanceModifier.onTap(action: Action?) = if (action != null) clickable(action) else this

/**
 * The widget for its current size. `tap` opens the route (or the config screen, or retries); `reverse` swaps the
 * direction when the stations are tapped. Previews pass neither.
 *
 * Glance text can't use a bundled font, so the widget uses the system font where the RN widget used Heebo.
 */
@Composable
fun WidgetContent(ui: WidgetUi, tap: Action?, reverse: Action?, layout: WidgetLayout? = null) {
    val size = LocalSize.current
    val direction = Direction(ui.rtl, hostIsRtl(LocalContext.current))
    // After a failure the whole widget retries, the stations included
    val stationsTap = if (ui.reversible && reverse != null && ui.tap !is WidgetTap.Retry) reverse else tap
    Box(
        GlanceModifier.fillMaxSize().appWidgetBackground()
            // The system radius exists from Android 12, where launchers round widgets; older ones stay square, as before
            .let { if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) it.cornerRadius(android.R.dimen.system_app_widget_background_radius) else it }
            .background(PhotoFallback).onTap(tap),
    ) {
        when (layout ?: WidgetLayouts.forSize(size.width.value, size.height.value)) {
            WidgetLayout.Compact -> Compact(ui, direction, stationsTap)
            WidgetLayout.Wide -> Wide(ui, direction, stationsTap, size.width, size.height)
            WidgetLayout.Large -> Large(ui, direction, stationsTap, size.width, size.height)
        }
    }
}

@Composable
private fun Photo(ui: WidgetUi) {
    ui.photo?.let { Image(ImageProvider(it), contentDescription = null, modifier = GlanceModifier.fillMaxSize(), contentScale = ContentScale.Crop) }
}

@Composable
private fun Stations(ui: WidgetUi, direction: Direction, stationsTap: Action?, titleSize: TextUnit, subtitleSize: TextUnit, arrow: Dp, gap: Dp, topGap: Dp) {
    Text(
        ui.title,
        modifier = GlanceModifier.fillMaxWidth().onTap(stationsTap),
        style = style(White, titleSize, FontWeight.Bold, direction.startText),
        maxLines = 1,
    )
    Row(
        GlanceModifier.fillMaxWidth().padding(top = topGap).onTap(stationsTap),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val items: List<@Composable RowScope.() -> Unit> = listOf(
            { Image(ImageProvider(if (ui.rtl) R.drawable.widget_arrow_left else R.drawable.widget_arrow_right), contentDescription = null, modifier = GlanceModifier.size(arrow)) },
            { Spacer(GlanceModifier.width(gap)) },
            { Text(ui.subtitle, modifier = GlanceModifier.defaultWeight(), style = style(White, subtitleSize, align = direction.startText), maxLines = 1) },
        )
        direction.ordered(items).forEach { it() }
    }
}

@Composable
private fun Label(ui: WidgetUi, size: TextUnit, next: Color) {
    val label = ui.label ?: return
    Text(label, style = style(if (ui.labelTone == LabelTone.Next) next else LaterLabel, size, FontWeight.Bold), maxLines = 1)
}

@Composable
private fun MetaLine(ui: WidgetUi, direction: Direction) {
    Row(GlanceModifier.fillMaxWidth(), horizontalAlignment = direction.start, verticalAlignment = Alignment.CenterVertically) {
        val items = buildList<@Composable RowScope.() -> Unit> {
            if (ui.platform.isNotEmpty()) add { Text(ui.platform, style = style(Meta, 12.sp), maxLines = 1) }
            if (ui.platform.isNotEmpty() && ui.train.isNotEmpty()) add { Text("‧", modifier = GlanceModifier.padding(horizontal = 8.dp), style = style(Meta, 12.sp)) }
            if (ui.train.isNotEmpty()) add { Text(ui.train, style = style(Meta, 12.sp), maxLines = 1) }
        }
        direction.ordered(items).forEach { it() }
    }
}

/** 2×2: the next train under the origin's photo. */
@Composable
private fun Compact(ui: WidgetUi, direction: Direction, stationsTap: Action?) {
    Box(GlanceModifier.fillMaxSize()) {
        Photo(ui)
        Column(GlanceModifier.fillMaxSize().background(Scrim).padding(12.dp), horizontalAlignment = direction.start) {
            Stations(ui, direction, stationsTap, 16.sp, 14.sp, arrow = 16.dp, gap = 4.dp, topGap = 4.dp)
            Column(
                GlanceModifier.fillMaxWidth().defaultWeight().padding(top = 6.dp, bottom = 8.dp),
                verticalAlignment = Alignment.Bottom,
                horizontalAlignment = direction.start,
            ) {
                Label(ui, 12.sp, NextLabel)
                Text(ui.time, modifier = GlanceModifier.padding(top = 2.dp), style = style(White, if (ui.twelveHour) 25.sp else 32.sp, FontWeight.Bold), maxLines = 1)
            }
            MetaLine(ui, direction)
        }
    }
}

/** 4×2 (and 5×2): the next train with its arrival, and the day's following departures beside it. */
@Composable
private fun Wide(ui: WidgetUi, direction: Direction, stationsTap: Action?, width: Dp, height: Dp) {
    val inner = width - 24.dp - 1.dp
    val leftWidth = inner * (1.2f / 2.2f)
    val rows = ui.rows.take(minOf(ui.sameDayRows, WidgetLayouts.wideRows(height.value)))
    Box(GlanceModifier.fillMaxSize()) {
        Photo(ui)
        Row(GlanceModifier.fillMaxSize().background(Scrim).padding(12.dp)) {
            val left: @Composable RowScope.() -> Unit = {
                Column(GlanceModifier.width(leftWidth).fillMaxHeight(), horizontalAlignment = direction.start) {
                    Stations(ui, direction, stationsTap, 16.sp, 14.sp, arrow = 16.dp, gap = 4.dp, topGap = 6.dp)
                    Column(
                        GlanceModifier.fillMaxWidth().defaultWeight().padding(top = 8.dp, bottom = 8.dp),
                        verticalAlignment = Alignment.Bottom,
                        horizontalAlignment = direction.start,
                    ) {
                        Label(ui, 12.sp, NextLabel)
                        Row(GlanceModifier.padding(top = 2.dp), verticalAlignment = Alignment.CenterVertically) {
                            val parts: List<@Composable RowScope.() -> Unit> = listOf(
                                { Text(ui.time, style = style(White, if (ui.twelveHour) 25.sp else 32.sp, FontWeight.Bold), maxLines = 1) },
                                { Spacer(GlanceModifier.width(12.dp)) },
                                {
                                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                        Text(ui.headers.arrival, style = style(ArrivalGrey, 10.sp), maxLines = 1)
                                        Text(ui.arrival, style = style(ArrivalGrey, if (ui.twelveHour) 15.sp else 18.sp, FontWeight.Bold), maxLines = 1)
                                    }
                                },
                            )
                            direction.ordered(parts).forEach { it() }
                        }
                    }
                    MetaLine(ui, direction)
                }
            }
            val separator: @Composable RowScope.() -> Unit = {
                // A Box: Glance's Spacer is a Space view, which draws no background
                Column(GlanceModifier.width(1.dp).fillMaxHeight().padding(vertical = 8.dp)) {
                    Box(GlanceModifier.fillMaxSize().background(Divider)) {}
                }
            }
            val right: @Composable RowScope.() -> Unit = {
                Column(direction.padding(GlanceModifier.defaultWeight().fillMaxHeight(), start = 16.dp)) {
                    Text(
                        ui.headers.upcoming,
                        modifier = GlanceModifier.fillMaxWidth().padding(bottom = 8.dp),
                        style = style(UpcomingHeader, 12.sp, FontWeight.Bold, TextAlign.Center),
                        maxLines = 1,
                    )
                    rows.forEach { row ->
                        Row(GlanceModifier.fillMaxWidth().padding(bottom = 3.dp)) {
                            val cells: List<@Composable RowScope.() -> Unit> = listOf(
                                { Text(row.departure, modifier = GlanceModifier.defaultWeight(), style = style(UpcomingTime, 14.sp, FontWeight.Bold, direction.startText), maxLines = 1) },
                                { Text(row.arrival, modifier = GlanceModifier.defaultWeight(), style = style(ArrivalGrey, 14.sp, align = direction.endText), maxLines = 1) },
                            )
                            direction.ordered(cells).forEach { it() }
                        }
                    }
                }
            }
            direction.ordered(listOf(left, separator, right)).forEach { it() }
        }
    }
}

private val TableWeights = listOf(1.05f, 0.95f, 1.6f, 1.0f, 0.65f)

/** 4×3: the next train's details over the photo, then a timetable of the following departures. */
@Composable
private fun Large(ui: WidgetUi, direction: Direction, stationsTap: Action?, width: Dp, height: Dp) {
    val tableWidth = width - 28.dp
    val columns = TableWeights.map { tableWidth * (it / TableWeights.sum()) }
    val rows = ui.rows.take(WidgetLayouts.largeRows(height.value))
    Column(GlanceModifier.fillMaxSize().background(White)) {
        Box(GlanceModifier.fillMaxWidth().height(165.dp)) {
            Photo(ui)
            Column(
                direction.padding(GlanceModifier.fillMaxSize().background(LargeScrim), start = 14.dp, top = 12.dp, end = 14.dp, bottom = 10.dp),
                horizontalAlignment = direction.start,
            ) {
                Stations(ui, direction, stationsTap, 17.sp, 13.5.sp, arrow = 14.dp, gap = 5.dp, topGap = 4.dp)
                Spacer(GlanceModifier.defaultWeight())
                if (ui.label != null) {
                    Column(GlanceModifier.padding(top = 6.dp, bottom = 2.dp)) { Label(ui, 11.sp, LargeNextLabel) }
                }
                // No train to detail (an error, no trains): the message instead, which the RN widget hid here
                if (ui.trainValue == WidgetUiFactory.NO_TRAIN && ui.platform.isNotEmpty()) {
                    Text(ui.platform, modifier = GlanceModifier.fillMaxWidth(), style = style(MetricLabel, 12.sp, align = direction.startText), maxLines = 2)
                } else Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
                    val metrics: List<@Composable RowScope.() -> Unit> = listOf(
                        { Text(ui.time, style = style(White, if (ui.twelveHour) 25.sp else 32.sp, FontWeight.Bold), maxLines = 1) },
                        { Spacer(GlanceModifier.width(14.dp)) },
                        { Metric(ui.headers.arrival, ui.arrival, direction, if (ui.twelveHour) 15.sp else 19.sp) },
                        { Metric(ui.headers.platform, ui.platformValue, direction) },
                        { Metric(ui.headers.trainNumber, ui.trainValue, direction) },
                    )
                    direction.ordered(metrics).forEach { it() }
                }
            }
        }
        Column(direction.padding(GlanceModifier.fillMaxWidth().defaultWeight().background(White), start = 14.dp, top = 8.dp, end = 14.dp, bottom = 6.dp)) {
            val headers = listOf(ui.headers.depart, ui.headers.arrive, ui.headers.duration, ui.headers.platform, ui.headers.train)
            TableRow(direction, columns, GlanceModifier.padding(bottom = 4.dp)) { index ->
                Text(
                    headers[index],
                    modifier = GlanceModifier.width(columns[index]),
                    style = style(TableHeader, if (index == 3) 9.5.sp else 10.sp, align = if (index == 4) direction.endText else direction.startText),
                    maxLines = 1,
                )
            }
            // Glance containers hold at most ten children, so the rows go in groups
            rows.chunked(5).forEach { group ->
                Column(GlanceModifier.fillMaxWidth()) {
                    group.forEach { row ->
                        Box(GlanceModifier.fillMaxWidth().height(1.dp).background(TableDivider)) {}
                        TableRow(direction, columns, GlanceModifier.height(28.dp)) { index ->
                            val (text, textStyle) = when (index) {
                                0 -> row.departure to style(TableText, 14.5.sp, FontWeight.Bold, direction.startText)
                                1 -> row.arrival to style(TableSecondary, 13.5.sp, align = direction.startText)
                                2 -> row.duration to style(TableSecondary, 13.sp, align = direction.startText)
                                3 -> row.platform to style(TableSecondary, 13.5.sp, align = direction.startText)
                                else -> row.train to style(TableHeader, 13.sp, align = direction.endText)
                            }
                            Text(text, modifier = GlanceModifier.width(columns[index]), style = textStyle, maxLines = 1)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun TableRow(direction: Direction, columns: List<Dp>, modifier: GlanceModifier, cell: @Composable (Int) -> Unit) {
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        direction.ordered(columns.indices.toList()).forEach { cell(it) }
    }
}

@Composable
private fun RowScope.Metric(label: String, value: String, direction: Direction, size: TextUnit = 19.sp) {
    Column(GlanceModifier.defaultWeight(), horizontalAlignment = direction.start) {
        Text(label, style = style(MetricLabel, 9.5.sp, FontWeight.Bold), maxLines = 1)
        Text(value, style = style(White, size, FontWeight.Bold), maxLines = 1)
    }
}

package com.betterrail.ui.routedetails

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterExitState
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.EaseOutCubic
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.betterrail.R
import com.betterrail.data.ride.LineState
import com.betterrail.data.routes.TrainCar
import com.betterrail.data.routes.TrainModel
import com.betterrail.data.trainpictures.TrainPicture
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.Heebo
import com.betterrail.ui.traininfo.CarArt
import com.betterrail.ui.traininfo.TrainImages
import com.betterrail.ui.traininfo.TrainPlace
import com.betterrail.ui.traininfo.TrainViewerState
import com.betterrail.ui.traininfo.carIn
import com.betterrail.ui.traininfo.drawCar

/** The train the rider boards at a station: its number and last stop, and with a [model] its picture, of one of its cars. */
data class BoardedTrain(
    val number: Int,
    val lastStop: String?,
    val lastStopChanged: Boolean,
    val model: TrainModel?,
    val cars: List<TrainCar> = emptyList(),
    val pictures: Map<String, TrainPicture> = emptyMap(),
    /** Shows the cars of a train without a [model] in a sheet */
    val onOpenInfo: (() -> Unit)? = null,
)

/**
 * A station the rider boards or leaves a train at, on the timeline's grid: the time, the line, then where and which platform.
 * On boarding, the train stands under them, in line with the text, over its number and last stop.
 */
@Composable
fun StationRow(
    stationName: String,
    time: String,
    delayedTime: String?,
    platform: Int,
    platformChanged: Boolean,
    /** The line reaching the station, and leaving it; hidden where the timeline starts or ends */
    top: LineState,
    bottom: LineState,
    boards: BoardedTrain? = null,
    /** Opens the train up close from its picture; without it the picture only shows */
    viewer: TrainViewerState? = null,
    /** A row under the platform, with its own height */
    footer: @Composable () -> Unit = {},
) {
    val colors = BetterRailTheme.colors
    val shown = delayedTime ?: time
    TimelineRow(
        top = top,
        bottom = bottom,
        node = TimelineNode.Station,
        nodeCenter = with(LocalDensity.current) { StationPadding + FirstLine.sp.toDp() / 2 },
        verticalAlignment = Alignment.Top,
        // The rider's own stations stand out from the ones the train passes, on the page
        modifier = Modifier.background(colors.secondaryBackground).semantics(mergeDescendants = true) {},
        time = {
            Column(Modifier.padding(top = StationPadding), horizontalAlignment = Alignment.End) {
                val size = if (shown.length > 5) 16f else 20f
                Text(shown, style = timeStyle(size), maxLines = 1, softWrap = false, autoSize = TextAutoSize.StepBased(8.sp, size.sp))
                if (delayedTime != null) {
                    Text(
                        time,
                        style = BetterRailTheme.skin.label(13f).tight(20f).copy(textDecoration = TextDecoration.LineThrough),
                        color = colors.label,
                        maxLines = 1,
                        softWrap = false,
                        autoSize = TextAutoSize.StepBased(8.sp, 13.sp),
                        modifier = Modifier.clearAndSetSemantics {},
                    )
                }
            }
        },
    ) {
        Column(Modifier.padding(top = StationPadding, bottom = StationPadding)) {
            Text(
                stationName.keepingDash(),
                style = BetterRailTheme.skin.subheading(18f).tight(FirstLine).copy(lineBreak = LineBreak.Heading),
                color = colors.text,
                modifier = Modifier.padding(end = TimelineGrid.Inset),
            )
            Platform(platform, platformChanged)
            if (boards != null) Boarded(boards, viewer)
            footer()
        }
    }
}

@Composable
private fun Platform(platform: Int, changed: Boolean) {
    val colors = BetterRailTheme.colors
    if (platform == 0) {
        Text(stringResource(R.string.routeDetails_noPlatformSet), style = BetterRailTheme.skin.label(15f).tight(22f), color = colors.label)
        return
    }
    Text(
        "${stringResource(R.string.routeDetails_platform)} $platform",
        style = BetterRailTheme.skin.label(15f, FontWeight.Bold).tight(22f),
        color = if (changed) Color.White else colors.text,
        modifier = if (!changed) Modifier else Modifier.padding(top = 2.dp).background(colors.destroy, RoundedCornerShape(6.dp)).padding(horizontal = 8.dp),
    )
}

/** The boarded train's picture over its number and last stop; a tap on them opens it up close, or its cars in a sheet. */
@Composable
private fun Boarded(train: BoardedTrain, viewer: TrainViewerState?) {
    val opens = if (train.model != null) viewer?.let { { it.open(train.number) } } else train.onOpenInfo
    val haptics = rememberHaptics()
    val touch = remember { MutableInteractionSource() }
    val pressed by touch.collectIsPressedAsState()
    val press = animateFloatAsState(if (pressed) 0.97f else 1f, label = "press")
    val open = if (opens == null) {
        Modifier
    } else {
        Modifier.testTag("route-details-train").clickable(touch, indication = null, onClickLabel = stringResource(R.string.routeDetails_trainInformation), role = Role.Button) {
            haptics.perform(HapticFeedbackType.ContextClick)
            opens()
        }
    }
    Column(open) {
        // Pulls in when the rail API lists the train's cars while the rider is looking
        AnimatedVisibility(train.model != null, enter = expandVertically(tween(300), expandFrom = Alignment.Top), exit = ExitTransition.None) {
            val away by transition.animateFloat({ tween(700, delayMillis = 150, easing = EaseOutCubic) }, label = "arrival") {
                if (it == EnterExitState.PreEnter) 1f else 0f
            }
            train.model?.let { model ->
                // The front car, or the one the rider last looked at
                val art = train.cars.getOrNull(viewer.carIn(train.cars, train.number))?.let(CarArt::of) ?: CarArt.front(model)
                CarOnCard(
                    art,
                    train.pictures.getValue(art.picture),
                    Modifier
                        .padding(top = 16.dp, end = TimelineGrid.Inset, bottom = 8.dp)
                        .widthIn(max = 400.dp)
                        .then(viewer?.card(train.number) ?: Modifier)
                        .graphicsLayer {
                            scaleX = press.value
                            scaleY = press.value
                        },
                    // The viewer has it while it's open
                    visible = { viewer?.trainNumber != train.number },
                ) { away }
            }
        }
        TrainLine(train, Modifier.padding(end = TimelineGrid.Inset))
    }
}

@Composable
private fun TrainLine(train: BoardedTrain, modifier: Modifier) {
    val colors = BetterRailTheme.colors
    val number = stringResource(R.string.serviceStatus_trainNumber, train.number.toString())
    val lastStop = train.lastStop?.let { stringResource(R.string.common_toStationName, it.keepingDash()) }
    Text(
        buildAnnotatedString {
            append(number)
            if (lastStop != null) {
                append(" ")
                if (train.lastStopChanged) withStyle(SpanStyle(color = colors.destroy, fontWeight = FontWeight.Bold)) { append(lastStop) } else append(lastStop)
            }
        },
        style = BetterRailTheme.skin.label(14f).tight(20f).copy(lineBreak = LineBreak.Heading),
        color = colors.label,
        modifier = modifier,
    )
}

/**
 * A car of the train, which faces the way the rider travels: its back in line with the text, its front at the screen's margin.
 * [away] is how far it still has to pull in, 0 to 1.
 */
@Composable
private fun CarOnCard(art: CarArt, picture: TrainPicture, modifier: Modifier, visible: () -> Boolean, away: () -> Float) {
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val density = LocalResources.current.displayMetrics.densityDpi
    // Read off the main thread: on it, the trip opened a frame or two late, and the card under the open train held up its swipes
    var loaded by remember(picture, density) { mutableStateOf(TrainImages.cached(picture, density)) }
    if (loaded == null) LaunchedEffect(picture, density) { loaded = TrainImages.load(picture, density) }
    Spacer(
        modifier
            .fillMaxWidth()
            .aspectRatio(art.cardWidth / CarArt.Height)
            .clipToBounds()
            .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
            .drawWithContent {
                val image = loaded
                if (!visible() || image == null) return@drawWithContent
                val bounds = Rect(Offset(away() * size.width * if (rtl) 1 else -1, 0f), size)
                drawCar(picture, image, TrainPlace.onCard(bounds, art, picture, start = 0f, runsLeft = rtl), start = 0f, runsLeft = rtl)
                // While it pulls in, it comes out of a soft edge beside the line
                val edge = minOf(1f, away() * 4) * 32.dp.toPx()
                if (edge > 0) {
                    val fade = Brush.horizontalGradient(
                        listOf(Color.Transparent, Color.Black),
                        startX = if (rtl) size.width else 0f, endX = if (rtl) size.width - edge else edge,
                    )
                    drawRect(fade, blendMode = BlendMode.DstIn)
                }
            },
    )
}

@Composable
private fun timeStyle(size: Float): TextStyle {
    val timeFont = BetterRailTheme.skin.timeFont
    val style = if (timeFont != null) {
        // Theme time fonts are set against 24
        TextStyle(fontFamily = timeFont.family, fontSize = (timeFont.size * size / 24f).sp, letterSpacing = (timeFont.letterSpacing * size / 24f).sp)
    } else {
        TextStyle(fontFamily = Heebo, fontWeight = FontWeight.Bold, fontSize = size.sp)
    }
    return style.copy(color = BetterRailTheme.colors.text).tight(FirstLine)
}

/** Lines of a set height, whatever the theme's font */
private fun TextStyle.tight(lineHeight: Float) =
    copy(lineHeight = lineHeight.sp, lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None))

/** "Jerusalem - Yitzhak Navon" breaks after its dash, not before it */
private fun String.keepingDash() = replace(" - ", "\u00A0- ")

private val StationPadding = 14.dp

/** The line height of the time and the station's name, sp */
private const val FirstLine = 26f

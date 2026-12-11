package com.betterrail.ui.voucher

import com.betterrail.ui.uppercaseInApp
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.InputTransformation
import androidx.compose.foundation.text.input.TextFieldBuffer
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.runtime.CompositionLocalProvider
import coil3.compose.AsyncImage
import com.betterrail.R
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.time.DateFormatting
import com.betterrail.data.time.locale
import com.betterrail.ui.components.ArrowCircle
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.Heebo
import com.betterrail.ui.use12HourClock
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import io.sentry.android.replay.sentryReplayMask
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter

private val HeroShadow = Shadow(Color.Black.copy(alpha = 0.6f), Offset(0f, 1f), 16f)
// The widget's muted gray for arrival, readable over the dimmed photo
private val Muted = Color(0xFFA1A1A6)
private val Pinky = Color(0xFFFA827E)

/** The trip on a dimmed station photo, styled like the home screen widget (voucher-hero.tsx). */
@Composable
fun VoucherHero(
    trainNumber: Int,
    departure: LocalDateTime,
    arrival: LocalDateTime,
    fromStationId: Int,
    toStationId: Int,
    stations: StationsRepository,
    modifier: Modifier = Modifier,
    height: Dp = 190.dp,
    shape: RoundedCornerShape = RoundedCornerShape(22.dp),
) {
    val language = currentLanguage()
    val twelveHour = use12HourClock()
    val name = { id: Int -> stations[id.toString()]?.name(language).orEmpty() }
    val details = stringResource(R.string.voucher_trainOnDate, trainNumber.toString(), departure.format(DateTimeFormatter.ofPattern("EEEE, d.M", language.locale())))
    // RN caps the hero's text at 1.1–1.3× and lets the card grow rather than clip
    val density = LocalDensity.current
    CompositionLocalProvider(LocalDensity provides Density(density.density, minOf(density.fontScale, 1.3f))) {
        Box(modifier.fillMaxWidth().heightIn(min = height).shadow(6.dp, shape).clip(shape).background(Color(0xFF1D1D1D))) {
            AsyncImage(stations[fromStationId.toString()]?.imageUri, null, contentScale = ContentScale.Crop, modifier = Modifier.matchParentSize().blur(1.5.dp))
            Box(Modifier.matchParentSize().background(Color.Black.copy(alpha = 0.74f)))
            Column(Modifier.fillMaxWidth().heightIn(min = height).padding(16.dp), verticalArrangement = Arrangement.SpaceBetween) {
                Column {
                    Text(name(fromStationId), style = heroStyle(18f, FontWeight.Bold, shadow = true), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Row(Modifier.padding(top = 2.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        ArrowCircle(15.dp, 12.dp)
                        Text(name(toStationId), style = heroStyle(15f, FontWeight.Medium, shadow = true), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
                Column {
                    Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        Column {
                            Text(stringResource(R.string.routes_departure).uppercaseInApp(), style = heroStyle(12f, FontWeight.SemiBold, Pinky).copy(letterSpacing = 0.4.sp))
                            Text(DateFormatting.time(departure, twelveHour), style = heroStyle(40f, FontWeight.ExtraBold, shadow = true).copy(lineHeight = 44.sp))
                        }
                        Column(Modifier.padding(bottom = 4.dp)) {
                            Text(stringResource(R.string.routes_arrival).uppercaseInApp(), style = heroStyle(12f, FontWeight.SemiBold, Muted).copy(letterSpacing = 0.4.sp))
                            Text(DateFormatting.time(arrival, twelveHour), style = heroStyle(26f, FontWeight.Bold, Muted).copy(lineHeight = 30.sp))
                        }
                    }
                    Text(details, style = heroStyle(13f, FontWeight.Medium, Color.White.copy(alpha = 0.8f)), maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 2.dp))
                }
            }
        }
    }
}

private fun heroStyle(size: Float, weight: FontWeight, color: Color = Color.White, shadow: Boolean = false) =
    TextStyle(fontFamily = Heebo, fontSize = size.sp, fontWeight = weight, color = color, shadow = if (shadow) HeroShadow else null)

/** Digit boxes over one hidden field, so the keyboard's SMS code autofill fills it in one go (code-input.tsx). */
@Composable
fun CodeInput(state: TextFieldState, length: Int, editable: Boolean, hasError: Boolean, modifier: Modifier = Modifier) {
    val colors = BetterRailTheme.colors
    val focus = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    // The field is disabled while a code is checked; the keyboard comes back for the next attempt
    LaunchedEffect(editable) {
        if (editable) {
            runCatching { focus.requestFocus() }
            keyboard?.show()
        }
    }
    // Codes are read left to right in every language. The field itself draws the boxes, so taps, long-press paste and
    // the keyboard's code suggestions all reach it (RN keeps its TextInput over the boxes for the same reason).
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        BasicTextField(
            state = state,
            inputTransformation = remember(length) { DigitsOnly(length) },
            enabled = editable,
            lineLimits = TextFieldLineLimits.SingleLine,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
            textStyle = TextStyle(color = Color.Transparent),
            cursorBrush = SolidColor(Color.Transparent),
            modifier = modifier
                .focusRequester(focus)
                .semantics { contentType = ContentType.SmsOtpCode },
            decorator = { field ->
                Box(contentAlignment = Alignment.Center) {
                    // Laid out for input and selection, drawn transparent under the boxes
                    Box(Modifier.matchParentSize()) { field() }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        repeat(length) { index ->
                            val active = index == state.text.length && editable
                            Box(
                                Modifier
                                    .size(50.dp, 60.dp)
                                    .background(colors.inputBackground, RoundedCornerShape(12.dp))
                                    .border(2.dp, if (hasError) colors.error else if (active) colors.primary else colors.separator, RoundedCornerShape(12.dp)),
                                contentAlignment = Alignment.Center,
                            ) {
                                Text(state.text.getOrNull(index)?.toString().orEmpty(), style = BetterRailTheme.skin.label(28f, FontWeight.Bold), color = colors.text)
                            }
                        }
                    }
                }
            },
        )
    }
}

/** Keeps the digits of a paste like "Code: 123-456" rather than rejecting it */
private class DigitsOnly(private val maxDigits: Int) : InputTransformation {
    override fun TextFieldBuffer.transformInput() {
        val digits = toString().filter(Char::isDigit).take(maxDigits)
        if (digits != toString()) replace(0, length, digits)
    }
}

/** Material filled icon buttons around the count; one adjustable element for accessibility (passenger-stepper.tsx). */
@Composable
fun PassengerStepper(value: Int, max: Int, onChange: (Int) -> Unit) {
    val colors = BetterRailTheme.colors
    val haptics = rememberHaptics()
    val label = stringResource(R.string.voucher_passengers)
    val change = { next: Int ->
        if (next in 1..max) {
            haptics.perform(HapticFeedbackType.SegmentTick)
            onChange(next)
        }
    }
    val buttonColors = IconButtonDefaults.filledIconButtonColors(
        containerColor = colors.primary,
        contentColor = colors.whiteText,
        disabledContainerColor = colors.disabled,
        disabledContentColor = colors.whiteText,
    )
    Row(
        Modifier.semantics(mergeDescendants = true) {
            contentDescription = label
            stateDescription = value.toString()
            progressBarRangeInfo = ProgressBarRangeInfo(value.toFloat(), 1f..max.toFloat(), steps = (max - 2).coerceAtLeast(0))
            setProgress { target ->
                change(target.toInt())
                true
            }
        },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(20.dp),
    ) {
        FilledIconButton(onClick = { change(value - 1) }, enabled = value > 1, colors = buttonColors, modifier = Modifier.size(48.dp)) {
            Icon(painterResource(R.drawable.ic_remove), contentDescription = stringResource(R.string.voucher_removePassenger), modifier = Modifier.size(24.dp))
        }
        Text(
            value.toString(),
            style = BetterRailTheme.skin.label(34f, FontWeight.Bold).copy(fontFeatureSettings = "tnum"),
            color = colors.text,
            textAlign = TextAlign.Center,
            modifier = Modifier.widthIn(min = 40.dp),
        )
        FilledIconButton(onClick = { change(value + 1) }, enabled = value < max, colors = buttonColors, modifier = Modifier.size(48.dp)) {
            Icon(painterResource(R.drawable.ic_add), contentDescription = stringResource(R.string.voucher_addPassenger), modifier = Modifier.size(24.dp))
        }
    }
}

/** The confirmation code as a QR code, like the one rail.co.il shows after ordering. */
@Composable
fun QrCode(value: String, size: Dp, modifier: Modifier = Modifier) {
    val matrix = remember(value) {
        QRCodeWriter().encode(value, BarcodeFormat.QR_CODE, 0, 0, mapOf(EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.M, EncodeHintType.MARGIN to 0))
    }
    Canvas(modifier.size(size).background(Color.White)) {
        val cell = this.size.width / matrix.width
        for (y in 0 until matrix.height) {
            for (x in 0 until matrix.width) {
                // Cells overlap by a hair so no seams show between them
                if (matrix[x, y]) drawRect(Color.Black, Offset(x * cell, y * cell), Size(cell + 0.5f, cell + 0.5f))
            }
        }
    }
}

/** Groups of four, isolated left to right so right-to-left text doesn't reorder them. */
fun formatConfirmationCode(code: String) = "⁦${code.replace(Regex("(\\d{4})(?=\\d)"), "$1 ")}⁩"

/** "050-123-4567", isolated left to right so the dashes don't reorder the groups inside right-to-left text. */
fun formatPhone(phone: String) = "⁦${phone.take(3)}-${phone.drop(3).take(3)}-${phone.drop(6)}⁩"

private const val NOTCH = 20
private const val DASH_COUNT = 22

/** A boarding pass: the trip on top, the scannable part below a tear line with notches cut into the edges. */
@Composable
fun BoardingPass(hero: @Composable () -> Unit, code: String, passengers: String, notchColor: Color) {
    val dark = BetterRailTheme.colors.isDark
    val shape = RoundedCornerShape(24.dp)
    Column(
        Modifier
            .fillMaxWidth()
            .then(if (dark) Modifier.border(1.dp, Color.White.copy(alpha = 0.1f), shape) else Modifier.shadow(12.dp, shape, ambientColor = Color.Black.copy(alpha = 0.1f), spotColor = Color.Black.copy(alpha = 0.25f)))
            .clip(shape)
            // White in dark mode too, so the QR code keeps its contrast for scanners
            .background(Color.White),
    ) {
        hero()
        Row(Modifier.fillMaxWidth().height(NOTCH.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.padding(end = 0.dp).size(NOTCH.dp).offsetHalf(start = true).background(notchColor, androidx.compose.foundation.shape.CircleShape))
            Row(Modifier.weight(1f).padding(horizontal = 12.dp), horizontalArrangement = Arrangement.SpaceBetween) {
                repeat(DASH_COUNT) { Box(Modifier.size(6.dp, 1.5.dp).background(Color(0xFFC7C7CC), RoundedCornerShape(1.dp))) }
            }
            Box(Modifier.size(NOTCH.dp).offsetHalf(start = false).background(notchColor, androidx.compose.foundation.shape.CircleShape))
        }
        Column(Modifier.fillMaxWidth().padding(top = 16.dp, bottom = 20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Column(Modifier.sentryReplayMask(), horizontalAlignment = Alignment.CenterHorizontally) {
                QrCode(code, 180.dp)
                // Selectable, as RN's, so the rider can copy it
                SelectionContainer {
                    Text(
                        formatConfirmationCode(code),
                        style = TextStyle(fontFamily = Heebo, fontSize = 20.sp, fontWeight = FontWeight.SemiBold, color = Color.Black, fontFeatureSettings = "tnum"),
                        modifier = Modifier.padding(top = 16.dp),
                    )
                }
            }
            Text(passengers, style = TextStyle(fontFamily = Heebo, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = Color.Black), modifier = Modifier.padding(top = 6.dp))
        }
    }
}

/** Pulls a notch half past the pass's edge, where the clip cuts it into a half circle. */
private fun Modifier.offsetHalf(start: Boolean) = this.then(
    Modifier.layout { measurable, constraints ->
        val placeable = measurable.measure(constraints)
        layout(placeable.width / 2, placeable.height) {
            placeable.placeRelative(if (start) -placeable.width / 2 else 0, 0)
        }
    },
)


package com.betterrail.ui.components

import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDefaults
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DatePickerState
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.betterrail.R
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset

/** Material's date picker in its dialog. On a phone in landscape it's only the month, with the buttons beside it. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DateDialog(state: DatePickerState, onPick: (LocalDate) -> Unit, onDismiss: () -> Unit) {
    val picker = state.withWeekdayLetters()
    val ok = @Composable {
        TextButton(onClick = {
            picker.selectedDateMillis?.let { onPick(Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate()) }
            onDismiss()
        }) { Text(stringResource(R.string.common_ok)) }
    }
    val cancel = @Composable { TextButton(onClick = onDismiss) { Text(stringResource(R.string.common_cancel)) } }

    if (!isPhoneInLandscape()) {
        DatePickerDialog(onDismissRequest = onDismiss, confirmButton = ok, dismissButton = cancel) { DatePicker(picker) }
        return
    }
    Dialog(onDismiss, DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(shape = DatePickerDefaults.shape, color = DatePickerDefaults.colors().containerColor, tonalElevation = DatePickerDefaults.TonalElevation) {
            Row(Modifier.padding(horizontal = 8.dp), verticalAlignment = Alignment.Bottom) {
                BoxWithConstraints {
                    // Its rows have fixed heights, a little too tall for the screen together. Smaller, a whole month shows
                    // without scrolling, so the picked day is never out of sight.
                    val density = LocalDensity.current
                    val fit = (maxHeight / MONTH_HEIGHT).coerceAtMost(1f)
                    CompositionLocalProvider(LocalDensity provides Density(density.density * fit, density.fontScale)) {
                        DatePicker(picker, Modifier.width(360.dp), title = null, headline = null, showModeToggle = false)
                    }
                }
                Column(Modifier.padding(bottom = 8.dp), horizontalAlignment = Alignment.End) {
                    ok()
                    cancel()
                }
            }
        }
    }
}

/** The month's name, then the weekdays and six weeks */
private val MONTH_HEIGHT = 56.dp + 48.dp * 7

/** A day as Material's date picker has it */
fun LocalDate.utcMillis(): Long = atStartOfDay().toInstant(ZoneOffset.UTC).toEpochMilli()

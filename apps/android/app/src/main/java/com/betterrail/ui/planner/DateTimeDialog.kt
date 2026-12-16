package com.betterrail.ui.planner

import androidx.compose.ui.text.style.TextAlign
import com.betterrail.data.time.locale
import java.time.format.DateTimeFormatter
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material.icons.filled.DateRange
import androidx.compose.material.icons.Icons
import android.icu.util.ULocale
import android.icu.text.RelativeDateTimeFormatter
import android.icu.text.DisplayContext
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.BasicAlertDialog
import androidx.compose.material3.ButtonGroupDefaults
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SelectableDates
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TimePicker
import androidx.compose.material3.ToggleButton
import androidx.compose.material3.ToggleButtonDefaults
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.betterrail.R
import com.betterrail.data.routes.DateType
import com.betterrail.data.time.DateFormatting
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.use12HourClock
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneOffset
import java.time.temporal.ChronoUnit

/**
 * Picks when to travel: a Leave at / Arrive at toggle, the day, and an M3 time picker.
 * Replaces the RN Android modal's tabs and date-time wheel.
 *
 * Set takes the draft and Cancel drops it. Back or a tap outside keeps it too ([onDismiss]), as swiping the iOS
 * sheet away does, with a null date when the rider left the date as it opened.
 */
@Composable
fun DateTimeDialog(
    initial: LocalDateTime,
    initialType: DateType,
    onCancel: () -> Unit,
    onDismiss: (LocalDateTime?, DateType) -> Unit,
    onConfirm: (LocalDateTime, DateType) -> Unit,
) {
    val language = currentLanguage()
    val colors = BetterRailTheme.colors
    val today = IsraelTime.now().toLocalDate()
    // Saveable, so a draft survives a process death (the time picker's state is saveable on its own)
    var type by rememberSaveable { mutableStateOf(initialType) }
    var date by rememberSaveable { mutableStateOf(initial.toLocalDate()) }
    var showDatePicker by rememberSaveable { mutableStateOf(false) }
    val timeState = rememberTimePickerState(initial.hour, initial.minute, is24Hour = !use12HourClock())
    // `initial` follows the clock while the planner shows "now"; a moved date is told apart from the one at opening
    val opened = rememberSaveable { initial }
    val picked = { LocalDateTime.of(date, LocalTime.of(timeState.hour, timeState.minute)) }

    BasicAlertDialog(onDismissRequest = { onDismiss(dismissedDate(opened, picked()), type) }) {
        Surface(shape = RoundedCornerShape(28.dp), color = colors.secondaryBackground, tonalElevation = 6.dp) {
            Column(
                Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 20.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Row(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(ButtonGroupDefaults.ConnectedSpaceBetween),
                ) {
                    DateType.entries.forEachIndexed { index, option ->
                        ToggleButton(
                            checked = type == option,
                            onCheckedChange = { type = option },
                            shapes = if (index == 0) ButtonGroupDefaults.connectedLeadingButtonShapes() else ButtonGroupDefaults.connectedTrailingButtonShapes(),
                            colors = ToggleButtonDefaults.colors(
                                checkedContainerColor = colors.primary,
                                checkedContentColor = colors.whiteText,
                                containerColor = colors.inputPlaceholderBackground,
                                contentColor = colors.text,
                            ),
                            modifier = Modifier.weight(1f).semantics { role = Role.RadioButton },
                        ) {
                            Text(
                                stringResource(if (option == DateType.Departure) R.string.plan_leaveAt else R.string.plan_arriveAt),
                                style = BetterRailTheme.skin.button(15f, androidx.compose.ui.text.font.FontWeight.Medium),
                            )
                        }
                    }
                }

                Row(
                    Modifier.fillMaxWidth().padding(top = 16.dp, bottom = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    val tomorrow = today.plusDays(1)
                    // Today and Tomorrow share the row's free width; the calendar chip keeps its own
                    FilterChip(
                        selected = date == today,
                        onClick = { date = today },
                        label = { Text(relativeDay(0, language), Modifier.fillMaxWidth(), textAlign = TextAlign.Center, maxLines = 1) },
                        modifier = Modifier.weight(1f),
                    )
                    FilterChip(
                        selected = date == tomorrow,
                        onClick = { date = tomorrow },
                        label = { Text(relativeDay(1, language), Modifier.fillMaxWidth(), textAlign = TextAlign.Center, maxLines = 1) },
                        modifier = Modifier.weight(1f),
                    )
                    val picked = date != today && date != tomorrow
                    FilterChip(
                        selected = picked,
                        onClick = { showDatePicker = true },
                        label = {
                            if (picked) Text(date.format(DateTimeFormatter.ofPattern("EEE, d MMM", language.locale())))
                            else Icon(Icons.Default.DateRange, contentDescription = stringResource(androidx.compose.material3.R.string.m3c_date_picker_headline), modifier = Modifier.size(18.dp))
                        },
                    )
                }

                TimePicker(state = timeState, modifier = Modifier.padding(top = 8.dp))

                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                    TextButton(onClick = onCancel) { Text(stringResource(R.string.common_cancel), color = colors.accentText) }
                    TextButton(onClick = { onConfirm(picked(), type) }) { Text(stringResource(R.string.common_set), color = colors.accentText, style = MaterialTheme.typography.labelLarge) }
                }
            }
        }
    }

    if (showDatePicker) {
        val todayUtc = today.atStartOfDay().toInstant(ZoneOffset.UTC).toEpochMilli()
        val pickerState = rememberDatePickerState(
            initialSelectedDateMillis = date.atStartOfDay().toInstant(ZoneOffset.UTC).toEpochMilli(),
            selectableDates = object : SelectableDates {
                // The RN picker's minimumDate is now; past days can't be picked
                override fun isSelectableDate(utcTimeMillis: Long) = utcTimeMillis >= todayUtc
                override fun isSelectableYear(year: Int) = year >= today.year
            },
        )
        DatePickerDialog(
            onDismissRequest = { showDatePicker = false },
            confirmButton = {
                TextButton(onClick = {
                    pickerState.selectedDateMillis?.let {
                        date = Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate()
                    }
                    showDatePicker = false
                }) { Text(stringResource(R.string.common_ok)) }
            },
            dismissButton = { TextButton(onClick = { showDatePicker = false }) { Text(stringResource(R.string.common_cancel)) } },
        ) {
            DatePicker(state = pickerState, modifier = Modifier.width(360.dp))
        }
    }
}

/**
 * The date Back or a tap outside keeps (RN `dismissedDate`): the picked one once it differs from the minute the
 * picker opened on, else null, so "now" and an earlier pick stay as they were when only the type changed.
 */
internal fun dismissedDate(opened: LocalDateTime, picked: LocalDateTime): LocalDateTime? =
    picked.takeIf { it != opened.truncatedTo(ChronoUnit.MINUTES) }

/** "Today" / "Tomorrow" in the app's language, in the platform's own wording. */
private fun relativeDay(daysAhead: Int, language: com.betterrail.data.stations.AppLanguage): String =
    RelativeDateTimeFormatter.getInstance(
        ULocale.forLocale(language.locale()),
        null,
        RelativeDateTimeFormatter.Style.LONG,
        DisplayContext.CAPITALIZATION_FOR_BEGINNING_OF_SENTENCE,
    ).format(
        if (daysAhead == 0) RelativeDateTimeFormatter.Direction.THIS else RelativeDateTimeFormatter.Direction.NEXT,
        RelativeDateTimeFormatter.AbsoluteUnit.DAY,
    )

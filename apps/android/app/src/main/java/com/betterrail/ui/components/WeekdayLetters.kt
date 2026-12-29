package com.betterrail.ui.components

import android.icu.text.DateFormatSymbols
import androidx.compose.material3.DatePickerState
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import java.util.Locale

/**
 * This picker with each weekday's own letter over its days. Material takes the first letter of the day's name, which is
 * the same all week in Hebrew (every day starts with "יום") and in Arabic (with "ال").
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun DatePickerState.withWeekdayLetters(): DatePickerState = remember(this) {
    apply { DatePickerWeekdays.of(this)?.setLetters(weekdayLetters(locale)) }
}

/**
 * The list is Material's own, writable behind its read-only type. Before Android 8 it isn't, and there the names stay:
 * they are short ones, not single letters.
 */
internal fun List<Pair<String, String>>.setLetters(letters: List<String>) {
    if (this !is ArrayList) return
    indices.forEach { this[it] = this[it].copy(second = letters[it]) }
}

/** Monday first, as in Material's picker */
private fun weekdayLetters(locale: Locale): List<String> {
    // Sunday is at 1
    val names = DateFormatSymbols.getInstance(locale).getWeekdays(DateFormatSymbols.STANDALONE, DateFormatSymbols.NARROW)
    return (2..7).map { names[it] } + names[1]
}

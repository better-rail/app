package com.betterrail.ui.components;

import androidx.compose.material3.BaseDatePickerStateImpl;
import androidx.compose.material3.DatePickerState;
import java.util.List;
import kotlin.Pair;

/**
 * The weekdays of a Material date picker, Monday first, as pairs of a full name and the letter shown over the days.
 * Material has no setting for them and keeps them internal to Kotlin, which Java can still read.
 */
final class DatePickerWeekdays {
    private DatePickerWeekdays() {}

    /** The picker's own list, or null for a state that isn't Material's */
    static List<Pair<String, String>> of(DatePickerState state) {
        return state instanceof BaseDatePickerStateImpl ? ((BaseDatePickerStateImpl) state).getCalendarModel().getWeekdayNames() : null;
    }
}

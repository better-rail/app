package com.betterrail.ui.components;

import static org.junit.Assert.assertEquals;

import androidx.compose.material3.internal.CalendarModelImpl;
import java.util.List;
import java.util.Locale;
import kotlin.Pair;
import org.junit.Test;

/** In Java, as the picker's calendar is internal to Material's Kotlin. Fails if an update no longer lets the letters be set. */
public class WeekdayLettersTest {
    @Test
    public void setsTheLettersAndKeepsTheFullNames() {
        List<Pair<String, String>> weekdays = new CalendarModelImpl(Locale.ENGLISH).getWeekdayNames();
        List<String> letters = List.of("ב׳", "ג׳", "ד׳", "ה׳", "ו׳", "ש׳", "א׳");

        WeekdayLettersKt.setLetters(weekdays, letters);

        assertEquals(letters, weekdays.stream().map(Pair::getSecond).toList());
        assertEquals("Monday", weekdays.get(0).getFirst());
        assertEquals("Sunday", weekdays.get(6).getFirst());
    }
}
